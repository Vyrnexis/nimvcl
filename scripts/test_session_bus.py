"""Run with dbus-run-session on Linux to exercise the live tray tests."""
import subprocess

import dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

WATCHER = "org.kde.StatusNotifierWatcher"


class TrayHost(dbus.service.Object):
    def __init__(self, bus):
        self.bus = bus
        self.items = set()
        super().__init__(dbus.service.BusName(WATCHER, bus=bus, do_not_queue=True),
                         "/StatusNotifierWatcher")

    @dbus.service.method(WATCHER, in_signature="s")
    def RegisterStatusNotifierItem(self, name):
        self.items.add(name)

    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="ss", out_signature="v")
    def Get(self, interface, name):
        if interface == WATCHER:
            if name == "IsStatusNotifierHostRegistered":
                return dbus.Boolean(True)
            if name == "RegisteredStatusNotifierItems":
                return dbus.Array(self.items.intersection(self.bus.list_names()), signature="s")
        raise dbus.exceptions.DBusException("Unknown property")


def main():
    DBusGMainLoop(set_as_default=True)
    host = TrayHost(dbus.SessionBus())
    loop = GLib.MainLoop()
    with subprocess.Popen(["bash", "scripts/test.sh", "-d:requireSessionBus",
                           "tdbus", "ttrayicon", "ttraylinks"]) as child:
        def check_exit():
            if child.poll() is None:
                return True
            loop.quit()
            return False

        GLib.timeout_add(100, check_exit)
        loop.run()
        if child.returncode:
            raise SystemExit(child.returncode)
        if not host.items:
            raise SystemExit("No tray item was registered")


if __name__ == "__main__":
    main()
