"""Windows-Settings-canonical network adapter enumeration.

The Npcap device list (``\\Device\\NPF_{GUID}``) on a typical Windows
host contains many entries that are not real adapters from the user's
point of view: Wi-Fi Direct virtual adapters, Hyper-V vSwitch shims,
WAN miniports, and assorted filter-driver pseudo-devices. Joining
that list to ``psutil.net_if_addrs()`` by MAC -- which is what the
older enumerator did -- produces duplicates whenever two NPF entries
share a MAC (NIC teaming, Hyper-V switches, USB tethering).

The fix is to drive the dropdown from the **Network Connections**
panel (``ncpa.cpl``) -- the same list Windows Settings shows -- and
intersect with Npcap. Adapters appear in ``ncpa.cpl`` iff they have a
``Connection`` subkey under the registry class
``{4d36e972-e325-11ce-bfc1-08002be10318}``. We use ``winreg`` to walk
that key, which needs no third-party dependency.

This module returns *only* the adapters Npcap can address (intersected
with ``scapy.arch.windows.get_windows_if_list``) and labels them with
their ``Connection.Name`` value, which is exactly what Settings shows.
"""
from __future__ import annotations

import logging
import winreg
from typing import Iterable

log = logging.getLogger("nishro.win_adapters")

# Network adapter class GUID. Any subkey here whose name is itself an
# adapter GUID (with a ``Connection`` sub-subkey) is something Windows
# considers a network connection.
_NET_CLASS = (
    r"SYSTEM\CurrentControlSet\Control\Network"
    r"\{4d36e972-e325-11ce-bfc1-08002be10318}"
)


def _enum_subkeys(handle) -> Iterable[str]:
    i = 0
    while True:
        try:
            yield winreg.EnumKey(handle, i)
        except OSError:
            return
        i += 1


def settings_adapters() -> list[dict]:
    """Return the list of adapters Windows itself surfaces in the
    Network Connections control panel, in registry order.

    Each entry: ``{guid, guid_braced, friendly_name, pnp, media_subtype}``.

    ``guid`` is lowercased and stripped of braces -- safe to compare
    against ``scapy.arch.windows.get_windows_if_list()`` GUIDs.
    """
    out: list[dict] = []
    try:
        with winreg.OpenKey(
            winreg.HKEY_LOCAL_MACHINE,
            _NET_CLASS,
            0,
            winreg.KEY_READ,
        ) as root:
            for sub in _enum_subkeys(root):
                if not (sub.startswith("{") and sub.endswith("}")):
                    continue
                # The Connection subkey is the marker that this adapter
                # is in ncpa.cpl. Adapters without it (e.g. some legacy
                # filter drivers) are skipped.
                try:
                    with winreg.OpenKey(root, sub + r"\Connection", 0, winreg.KEY_READ) as ck:
                        try:
                            name, _ = winreg.QueryValueEx(ck, "Name")
                        except OSError:
                            continue
                        try:
                            pnp, _ = winreg.QueryValueEx(ck, "PnpInstanceID")
                        except OSError:
                            pnp = ""
                        try:
                            media, _ = winreg.QueryValueEx(ck, "MediaSubType")
                        except OSError:
                            media = 0
                        try:
                            show_icon, _ = winreg.QueryValueEx(ck, "ShowIcon")
                        except OSError:
                            show_icon = 1
                except OSError:
                    continue
                # Adapters with ShowIcon=0 are explicitly hidden from
                # the Connections panel by Windows itself (typical for
                # tunnel pseudo-adapters). Honour that hint.
                if show_icon == 0:
                    continue
                out.append({
                    "guid": sub.strip("{}").lower(),
                    "guid_braced": sub,
                    "friendly_name": str(name) if name else "",
                    "pnp": str(pnp) if pnp else "",
                    "media_subtype": int(media) if isinstance(media, int) else 0,
                })
    except FileNotFoundError:
        log.warning("network class registry key missing -- can't enumerate adapters")
    except PermissionError:
        log.warning("registry read denied for network class key")
    except Exception:  # noqa: BLE001
        log.exception("settings_adapters enumeration failed")
    return out
