#!/usr/bin/env python3
# 炉石/战网托盘启动器: 注册一个自己的 StatusNotifierItem 进 quickshell 的 tray,
# 用菜单控制战网/炉石。完全绕开 wine explorer 的 XEMBED systray(那个图标 embed
# 不可控、跟外部 host 抢 selection), 因此 100% 可靠。
import os
import pathlib
import subprocess

import gi

gi.require_version("Gtk", "3.0")
gi.require_version("AyatanaAppIndicator3", "0.1")

from gi.repository import AyatanaAppIndicator3 as appindicator
from gi.repository import Gtk

HOME = pathlib.Path.home()
INSTALL_SH = str(HOME / "hearthstone-cn" / "install.sh")
GAMEDIR = str(HOME / "hearthstone-cn" / "prefix")
WINESERVER = str(
    HOME
    / ".local/share/lutris/runners/wine"
    / "wine-tkg-ntsync-10.13-wow64-x86_64/bin/wineserver"
)


def _spawn_in_session(command: str) -> None:
    # 经 niri 在完整桌面会话环境启动, 脱离托盘进程 (否则战网图形 surface 会创建失败)
    subprocess.Popen(["niri", "msg", "action", "spawn-sh", "--", command])


def _open_battlenet(_item: Gtk.MenuItem) -> None:
    _spawn_in_session(f"{INSTALL_SH} show")


def _launch_hearthstone(_item: Gtk.MenuItem) -> None:
    _spawn_in_session(f"{INSTALL_SH} hs")


def _restart_battlenet(_item: Gtk.MenuItem) -> None:
    _spawn_in_session(f"{INSTALL_SH} run")


def _quit_battlenet(_item: Gtk.MenuItem) -> None:
    subprocess.Popen([WINESERVER, "-k"], env=dict(os.environ, WINEPREFIX=GAMEDIR))


def _build_menu() -> Gtk.Menu:
    menu = Gtk.Menu()
    entries = (
        ("打开/召回战网", _open_battlenet),
        ("启动炉石", _launch_hearthstone),
        ("重启战网", _restart_battlenet),
        (None, None),
        ("退出战网", _quit_battlenet),
        ("退出托盘", lambda _item: Gtk.main_quit()),
    )
    for label, callback in entries:
        if label is None:
            menu.append(Gtk.SeparatorMenuItem())
            continue
        item = Gtk.MenuItem(label=label)
        item.connect("activate", callback)
        menu.append(item)
    menu.show_all()
    return menu


def main() -> None:
    indicator = appindicator.Indicator.new(
        "hearthstone-cn-tray",
        "input-gaming",
        appindicator.IndicatorCategory.APPLICATION_STATUS,
    )
    indicator.set_status(appindicator.IndicatorStatus.ACTIVE)
    indicator.set_title("炉石 / 战网")
    indicator.set_menu(_build_menu())
    Gtk.main()


if __name__ == "__main__":
    main()
