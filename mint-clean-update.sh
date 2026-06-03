#!/usr/bin/env bash

# ป้องกันไม่ให้สคริปต์ทำงานต่อถ้ามีคำสั่งพัง
set -e

# กำหนดค่าเริ่มต้นของโหมดต่างๆ
SILENT=false
INTERACTIVE=false

# ตรวจสอบพารามิเตอร์ที่ผู้ใช้ใส่เข้ามา
for arg in "$@"; do
    case $arg in
        -s|--silent)      SILENT=true ;;
        -i|--interactive) INTERACTIVE=true ;;
        *) echo "ตัวเลือกที่ไม่รู้จัก: $arg (ลองใช้ -s สำหรับโหมดเงียบ หรือ -i สำหรับโหมดโต้ตอบ)"; exit 1 ;;
    esac
done

# ระบบเซฟตี้: ถ้าเลือกโหมดเงียบแล้ว จะตัดโหมดอินเตอร์แอคทีฟออกทันทีเพื่อป้องกันสคริปต์ค้าง
if [ "$SILENT" = true ]; then
    INTERACTIVE=false
fi

# ฟังก์ชันสำหรับควบคุมการพิมพ์ข้อความ (ถ้าเปิดโหมดเงียบ จะไม่พิมพ์อะไรเลย)
log_echo() {
    if [ "$SILENT" = false ]; then
        echo -e "$@"
    fi
}

# ฟังก์ชันสำหรับถามผู้ใช้ในโหมด Interactive
ask_permission() {
    if [ "$INTERACTIVE" = true ]; then
        read -p "❓ คุณต้องการดำเนินการขั้นตอนย่อยนี้ใช่หรือไม่? (y/N): " response
        case "$response" in
            [yY][eE][sS]|[yY]) true ;;
            *) false ;;
        esac
    else
        true
    fi
}

# ค้นหา User จริงที่รันสคริปต์
REAL_USER=$(logname 2>/dev/null || echo $USER)
USER_HOME=$(eval echo ~$REAL_USER)

# หากเปิดโหมดเงียบ ให้โยน Output ทั้งหมดไปที่ /dev/null
if [ "$SILENT" = true ]; then
    exec > /dev/null 2>&1
fi

log_echo "=== 1. อัปเดตรายชื่อแพ็คเกจ ==="
sudo apt update

log_echo "\n=== 2. อัปเกรดระบบ (ระบบข้ามไดรเวอร์ Nvidia เวอร์ชันอื่นโดยอัตโนมัติ) ==="
sudo apt upgrade -y


# === เริ่มท่อนโค้ดล้าง Kernel เก่าเหลือเฉพาะตัวปัจจุบันและตัวรองล่าสุด ===
log_echo "\n=== 3. กำลังคำนวณเพื่อลบ Kernel เก่าเก็บ... ==="

CURRENT_KERNEL=$(uname -r | cut -d'-' -f1,2)
KEEP_KERNELS=$(dpkg --list | grep -E '^ii[[:space:]]+linux-image-[0-9]' | awk '{print $2}' | sed 's/linux-image-//' | sort -V | tail -n 2)

# [ระบบเซฟตี้] ตรวจสอบความถูกต้องเพื่อป้องกันการลบ Kernel ทั้งหมด
if ! echo "$KEEP_KERNELS" | grep -q "$(uname -r | sed 's/-generic//')"; then
    log_echo "❌ [ข้อผิดพลาด] ตรรกะคำนวณ Kernel ผิดพลาด เพื่อความปลอดภัยระบบจะไม่ลบ Kernel ใดๆ ทั้งสิ้น"
    exit 1
fi

for k_ver in $(dpkg --list | grep -E '^ii[[:space:]]+linux-image-[0-9]' | awk '{print $2}' | sed 's/linux-image-//' | sort -V); do
    if ! echo "$KEEP_KERNELS" | grep -q "$k_ver"; then
        log_echo "🗑️  พบ Kernel เก่าเวอร์ชัน: $k_ver"
        if ask_permission; then
            log_echo "   -> กำลังถอนรากถอนโคน..."
            sudo apt purge -y ".*linux-.*$k_ver.*" > /dev/null 2>&1 || true
        else
            log_echo "   -> ข้ามการลบ Kernel $k_ver"
        fi
    fi
done
# === จบท่อนโค้ดล้าง Kernel ===


log_echo "\n=== 4. ทวงคืนพื้นที่ HDD ระดับระบบ (System Space Cleanup) ==="
if ask_permission; then
    sudo apt autoremove --purge -y
    sudo apt clean
    log_echo "🧹 กำลังล้าง System Journal Logs ให้เหลือย้อนหลังแค่ 7 วัน..."
    sudo journalctl --vacuum-time=7d
    log_echo "⚡ กำลังล้าง DNS Cache ของระบบ..."
    sudo systemd-resolve --flush-caches 2>/dev/null || true
fi


# === เริ่มท่อนโค้ดล้าง Browser, Pip และ ถังขยะ ===
log_echo "\n=== 5. ทำความสะอาดพื้นที่ใช้งานของผู้ใช้ (User Space Cleanup) ==="

# --- 1. ล้างถังขยะ (Recycle Bin / Trash) ---
TRASH_DIR="$USER_HOME/.local/share/Trash"
if [ -d "$TRASH_DIR" ]; then
    TRASH_SIZE=$(du -sh "$TRASH_DIR" 2>/dev/null | awk '{print $1}')
    if [ "$TRASH_SIZE" != "0" ] && [ ! -z "$TRASH_SIZE" ]; then
        log_echo "🗑️  พบถังขยะ (Recycle Bin)... [ขนาด: $TRASH_SIZE]"
        if ask_permission; then
            rm -rf "$TRASH_DIR/files"/* "$TRASH_DIR/info"/* 2>/dev/null || true
            log_echo "   -> เคลียร์ถังขยะเรียบร้อย"
        fi
    else
        log_echo "🗑️  ถังขยะว่างเปล่าอยู่แล้ว"
    fi
fi

# --- 2. ล้าง Pip Install Cache ---
if sudo -u "$REAL_USER" command -v pip &> /dev/null; then
    PIP_INFO=$(sudo -u "$REAL_USER" pip cache info 2>/dev/null || echo "")
    PIP_SIZE=$(echo "$PIP_INFO" | grep "Total size:" | awk -F': ' '{print $2}')
    
    if [ ! -z "$PIP_SIZE" ] && [ "$PIP_SIZE" != "0B" ] && [ "$PIP_SIZE" != "0 bytes" ]; then
        log_echo "📦 พบ Pip Cache... [ขนาด: $PIP_SIZE]"
        if ask_permission; then
            sudo -u "$REAL_USER" pip cache purge >/dev/null 2>&1 || true
            log_echo "   -> ล้าง Pip Cache สำเร็จ"
        fi
    else
        log_echo "📦 Pip Cache ว่างเปล่าอยู่แล้ว"
    fi
fi

# --- 3. ล้างแคชเว็บบราวเซอร์ (Firefox, Chrome, Brave) ---
log_echo "🌐 กำลังตรวจสอบและล้างแคชเว็บบราวเซอร์..."

declare -A BROWSER_CACHES
BROWSER_CACHES=(
    ["Firefox"]="$USER_HOME/.cache/mozilla/firefox"
    ["Google Chrome"]="$USER_HOME/.cache/google-chrome"
    ["Brave Browser"]="$USER_HOME/.cache/BraveSoftware/Brave-Browser"
)

for browser in "${!BROWSER_CACHES[@]}"; do
    CACHE_PATH="${BROWSER_CACHES[$browser]}"
    if [ "$browser" == "Firefox" ] && [ -d "$CACHE_PATH" ]; then
        CACHE_PATH=$(find "$CACHE_PATH" -maxdepth 2 -type d -name "*cache*" 2>/dev/null | head -n 1 || echo "$CACHE_PATH")
    fi

    if [ -d "$CACHE_PATH" ] && [ "$CACHE_PATH" != "$USER_HOME" ]; then
        B_SIZE=$(du -sh "$CACHE_PATH" 2>/dev/null | awk '{print $1}')
        if [ "$B_SIZE" != "0" ] && [ ! -z "$B_SIZE" ]; then
            log_echo "   - พบแคช $browser ขนาด $B_SIZE"
            if ask_permission; then
                find "$CACHE_PATH" -type f -delete 2>/dev/null || rm -rf "$CACHE_PATH"/* 2>/dev/null || true
                log_echo "     -> ล้างแคช $browser สำเร็จ"
            fi
        else
            log_echo "   - แคช $browser: ว่างเปล่า"
        fi
    fi
done
# === จบท่อนโค้ดล้าง Browser, Pip และ ถังขยะ ===


log_echo "\n=== 6. ตรวจสอบความสมบูรณ์ของไดรเวอร์หลังอัปเดต ==="
if [ "$SILENT" = false ]; then
    echo -n "เวอร์ชันไดรเวอร์ปัจจุบัน: "
    nvidia-smi --query-gpu=driver_version --format=csv,noheader || echo "⚠️ nvidia-smi มีปัญหา แนะนำให้รีบูตเครื่อง"
fi

log_echo "\n✨ [สำเร็จ] ระบบและพื้นที่จัดเก็บข้อมูลของคุณได้รับการดูแลและอัปเดตอย่างสมบูรณ์แบบแล้วครับ!"
