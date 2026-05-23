#!/usr/bin/env bash
#
# 国服暴雪战网 + 炉石传说 安装/启动脚本 (Linux 原生 wine)
# ------------------------------------------------------------------
# 等价翻译自 winegame.net 的 Lutris 脚本 blizzard-battlenet-02-64winedxvk
# (作者"老虎会游泳")。每一步都是明文 wine 命令,可逐行理解和修改。
#
# runner: wine-tkg-ntsync-10.13-wow64  (已解压在 lutris runner 目录)
#   - ntsync = 内核态同步,避开 fsync 在 wine-mono 嵌套 MSI 上的死锁
#   - wow64  = 单 wine 二进制同时处理 32/64 位,不需要 32 位库
#
# 结构: 配置 → 环境 → 引擎层(通用 wine 配置) → 游戏层(战网+炉石) → 命令分发
#
# 用法:
#   ./install.sh          安装战网(创建 prefix + DXVK + 配置 + 跑安装器)
#   ./install.sh run      启动战网客户端(登录国服账号、装炉石都在这里)
#   ./install.sh hs       装好炉石后,直接拉起炉石(绕过战网界面)
# ==================================================================
set -euo pipefail

# ============ 可改配置 ============
GAMEDIR="${GAMEDIR:-$HOME/hearthstone-cn/prefix}"   # wine prefix(战网+炉石都装这)
RUNNER="${RUNNER:-$HOME/.local/share/lutris/runners/wine/wine-tkg-ntsync-10.13-wow64-x86_64}"
PROXY="${PROXY:-http://127.0.0.1:7890}"             # 代理:仅 github 组件下载用;国服 CDN 直连
# ==================================

export WINEPREFIX="$GAMEDIR"
export WINEARCH=win64
export WINE="$RUNNER/bin/wine"
export WINE64="$RUNNER/bin/wine"          # wow64-only: 指向同一个 wine,兼容 winetricks
export WINESERVER="$RUNNER/bin/wineserver"
export PATH="$GAMEDIR/bin:$RUNNER/bin:$PATH"   # $GAMEDIR/bin: 登录用 xdg-open wrapper(见 browser_wrapper)
# 禁 .NET(mono)/IE(gecko): 战网+炉石用不到,跳过=更快且避免 mono 安装坑
# 禁 winemenubuilder: 不创建快捷方式;  禁 winedbg: 崩溃不弹调试器
export WINEDLLOVERRIDES="mscoree=d;mshtml=d;winemenubuilder.exe=d;winedbg.exe=d"
export DXVK_CONFIG_FILE="$GAMEDIR/dxvk.conf"
export DXVK_STATE_CACHE_PATH="$GAMEDIR"
export STAGING_SHARED_MEMORY=1
export WINEDEBUG="${WINEDEBUG:-fixme-all}"          # 少刷日志

BNET_EXE='C:\Program Files (x86)\Battle.net\Battle.net.exe'

die() { echo "错误: $*" >&2; exit 1; }
[ -x "$WINE" ] || die "找不到 wine runner: $WINE"

# 幂等保证: 开跑前清掉本 prefix 残留的 wine 进程。各步用 `wineserver -w` 等 wine 操作收尾,
# 而上次运行(或只关了窗口、没退干净的战网)留下的常驻 wineserver 会让它死等。先清零 =
# 每次都从干净状态开始, 脚本可反复执行。
reset_wine() {
    "$WINESERVER" -k 2>/dev/null || true
}

# 启动托盘(若未运行)。tray.py 注册自己的 SNI item 进 quickshell, 提供召回/启动/退出菜单,
# 不依赖战网的 systray。随 run/hs 起, 用时才在, 不开机自启。
ensure_tray() {
    if pgrep -f "[t]ray\.py" >/dev/null 2>&1; then
        return
    fi
    setsid /usr/bin/python3 "$(dirname "$(readlink -f "$0")")/tray.py" >/dev/null 2>&1 &
}

# ============================================================
# 引擎层:通用 wine 配置,与具体游戏无关(换游戏可整段复用)
# ============================================================

create_prefix() {
    echo ">>> [1/7] 创建 64 位 wine prefix (ntsync, 不装 mono)..."
    mkdir -p "$GAMEDIR"
    "$WINE" wineboot --init
    "$WINESERVER" -w
}

install_dxvk() {
    echo ">>> [2/7] 装 DXVK(D3D11->Vulkan) + d3dcompiler_47(shader 编译器, 炉石必需), 写 dxvk.conf..."
    # 这两个组件从 github 下,走代理;装完即恢复直连
    http_proxy="$PROXY" https_proxy="$PROXY" winetricks -q --force dxvk d3dcompiler_47
    printf 'dxgi.nvapiHack = False\n' > "$GAMEDIR/dxvk.conf"
}

setup_registry() {
    echo ">>> [3/7] 注册表调优: 禁 locationapi + 启用 DXVA2 视频加速 + 禁止 wine 装饰窗口..."
    "$WINE" reg add 'HKCU\Software\Wine\DllOverrides'  /v locationapi /d "" /f
    "$WINE" reg add 'HKCU\Software\Wine\DXVA2'         /v backend     /d va /f
    "$WINE" reg add 'HKCU\Software\Wine\X11 Driver'    /v Decorated   /d N  /f
}

install_fonts() {
    echo ">>> [4/7] 下载并安装中文字体 (修复战网/炉石界面方块字)..."
    # 复刻原 lutris 脚本的 cmdfonts/extract/set_regedit_file: 下字体包->解压->导 reg。
    # 缺这步则 prefix 无中文字体, 界面 CJK 显示为 □□□。
    local fonts_url='https://file.winegame.net/cache/wine/fonts/MicrosoftYaHeiMono-20221214.tar.xz'
    local fonts_archive="$GAMEDIR/MicrosoftYaHeiMono.tar.xz"
    local fonts_dir="$GAMEDIR/drive_c/windows/Fonts"
    mkdir -p "$fonts_dir"
    [ -f "$fonts_archive" ] || curl -fL -o "$fonts_archive" "$fonts_url"
    tar -xf "$fonts_archive" -C "$fonts_dir"
    "$WINE" regedit "$fonts_dir/MicrosoftYaHeiMono.reg"
    "$WINESERVER" -w
}

# 国服战网登录走系统浏览器(网易通行证)。chrome 的沙箱在 wine 嵌套全新启动时会 SIGSYS
# 崩溃,而 firefox 不受影响。winebrowser 经 PATH 查找 xdg-open,这里放一个只对本脚本生效
# 的 xdg-open,强制用 firefox(setsid 脱离 wine 进程树、后台启动不挂住 winebrowser)。
# 仅 $GAMEDIR/bin 在 PATH 最前时生效,不改动系统默认浏览器。run/hs 启动前调用。
browser_wrapper() {
    mkdir -p "$GAMEDIR/bin"
    cat > "$GAMEDIR/bin/xdg-open" <<'WRAP'
#!/bin/sh
setsid firefox "$@" >/dev/null 2>&1 &
WRAP
    chmod +x "$GAMEDIR/bin/xdg-open"
}

# ============================================================
# 游戏层:战网 + 炉石特定配置
# ============================================================

write_bnet_config() {
    echo ">>> [5/7] 写战网配置(关声音/硬件加速/串流, wine 下更稳)..."
    local bnet_dir="$GAMEDIR/drive_c/users/$USER/Application Data/Battle.net"
    mkdir -p "$bnet_dir"
    cat > "$bnet_dir/Battle.net.config" <<'JSON'
{
  "Client": {
    "GameLaunchWindowBehavior": "0",
    "GameSearch": { "BackgroundSearch": "true" },
    "HardwareAcceleration": "false",
    "HideOnClose": "true",
    "Sound": { "Enabled": "false" },
    "Streaming": { "StreamingEnabled": "false" }
  }
}
JSON
}

fix_hearthstone() {
    echo ">>> [6/7] 炉石启动修复 (hasseennewcinematic)..."
    local hs_dir="$GAMEDIR/drive_c/users/$USER/Local Settings/Application Data/Blizzard/Hearthstone"
    mkdir -p "$hs_dir"
    printf 'hasseennewcinematic=True\n' > "$hs_dir/options.txt"
}

run_setup() {
    echo ">>> [7/7] 下载国服战网安装器并运行..."
    local setup="$GAMEDIR/Battle.net-Setup-CN.exe"
    [ -f "$setup" ] || curl -fL -o "$setup" \
        'https://downloader.battlenet.com.cn/download/getInstallerForGame?os=win&gameProgram=BATTLENET_APP&version=Live'
    cat <<'TIP'
============================================================
战网安装器即将打开,在弹出窗口里:
  1. 必须装到默认路径 (C:\Program Files (x86)\Battle.net),改路径会失败!
  2. 装完出现登录窗 -> 直接关掉,先别登录
  界面点不动 -> Alt+Tab;  设置窗找不到 -> Alt+Tab 再 Shift+Alt+Tab
============================================================
TIP
    "$WINE" "$setup"
    "$WINESERVER" -w
    echo
    echo "✓ 战网安装完成。下一步启动战网登录国服账号、装炉石:  $0 run"
}

# ============================================================
# 命令
# ============================================================

cmd_install() {
    reset_wine
    create_prefix
    install_dxvk
    setup_registry
    install_fonts
    write_bnet_config
    fix_hearthstone
    run_setup
}

cmd_run() {
    reset_wine
    ensure_tray
    browser_wrapper
    echo ">>> 启动国服战网 (登录账号 / 安装炉石都在这里)..."
    "$WINE" "$BNET_EXE" &
    "$WINESERVER" -w
}

cmd_hs() {
    reset_wine
    ensure_tray
    browser_wrapper
    echo ">>> 直接拉起炉石 (WTCG)..."
    "$WINE" "$BNET_EXE" --exec="launch WTCG" &
    "$WINESERVER" -w
}

cmd_show() {
    # 召回/启动战网窗口: 不 reset(保留登录态), 战网单实例会 show 现有窗口或新启动。
    # 供托盘 tray.py 的"打开/召回战网"调用。
    browser_wrapper
    echo ">>> 召回/启动战网窗口..."
    "$WINE" "$BNET_EXE" &
}

case "${1:-install}" in
    install|"") cmd_install ;;
    run)        cmd_run ;;
    hs)         cmd_hs ;;
    show)       cmd_show ;;
    *)          die "未知命令: $1 (可用: install | run | hs | show)" ;;
esac
