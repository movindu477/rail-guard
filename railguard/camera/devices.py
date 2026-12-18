"""Which camera is at which index, by name and USB id.

OpenCV numbers cameras and nothing else. On the development laptop index 0 is
the built-in webcam and index 1 is the ELP, and the two are easy to swap: plug
the ELP into another port, start OBS, or open the wrong index, and the
pipeline runs happily on the wrong lens. Every distance would then be wrong,
because the focal length (fx 1820) belongs to the ELP, and nothing on screen
would say so.

So the camera is identified by its USB vendor and product id, read from
DirectShow, which is also where OpenCV's CAP_DSHOW index comes from: the n-th
device DirectShow lists is index n. The name alone is not enough, because "HD
USB CAMERA" is what many cheap cameras call themselves.

Measured on the development laptop, 18 Dec 2026:

    0  USB2.0 HD UVC WebCam   usb 322e:2233   built-in webcam, 1280x720 only
    1  HD USB CAMERA          usb 32e4:0317   the ELP
    2  OBS Virtual Camera     (no usb id)     opens only while OBS runs
"""

import base64
import re
import subprocess
import sys

# The ELP the calibration (camera/calibration/elp_wide_measured.npz) was made with.
ELP_USB_ID = "32e4:0317"
ELP_LABEL = "ELP"

# DirectShow's own list of video input devices, in its order, one per line:
# "<index>|<friendly name>|<device path>". The device path carries the USB id.
_PS_LIST = r'''
$src = @"
using System;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
public static class RgDShowList {
  [ComImport, Guid("29840822-5B84-11D0-BD3B-00A0C911CE86"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface ICreateDevEnum { [PreserveSig] int CreateClassEnumerator([In] ref Guid cat, out IEnumMoniker e, int flags); }
  [ComImport, Guid("55272A00-42CB-11CE-8135-00AA004BB851"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IPropertyBag {
    [PreserveSig] int Read([MarshalAs(UnmanagedType.LPWStr)] string name, ref object val, IntPtr log);
    [PreserveSig] int Write(string name, ref object val);
  }
  public static string[] List() {
    var dev = (ICreateDevEnum)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("62BE5D10-60EB-11d0-BD3B-00A0C911CE86")));
    var cat = new Guid("860BB310-5D01-11d0-BD3B-00A0C911CE86");
    IEnumMoniker em; var res = new System.Collections.Generic.List<string>();
    if (dev.CreateClassEnumerator(ref cat, out em, 0) != 0 || em == null) return res.ToArray();
    var m = new IMoniker[1];
    while (em.Next(1, m, IntPtr.Zero) == 0) {
      object bagObj; var iid = typeof(IPropertyBag).GUID;
      m[0].BindToStorage(null, null, ref iid, out bagObj);
      var bag = (IPropertyBag)bagObj;
      object name = null, path = null;
      bag.Read("FriendlyName", ref name, IntPtr.Zero);
      bag.Read("DevicePath", ref path, IntPtr.Zero);
      res.Add(name + "|" + path);
    }
    return res.ToArray();
  }
}
"@
Add-Type -TypeDefinition $src
$i = 0; foreach ($d in [RgDShowList]::List()) { "$i|$d"; $i++ }
'''

_USB = re.compile(r"vid_([0-9a-f]{4})&pid_([0-9a-f]{4})", re.IGNORECASE)


def parse_device_list(text):
    """Devices from the lines _PS_LIST prints, in index order."""
    out = []
    for line in text.splitlines():
        parts = line.strip().split("|", 2)
        if len(parts) < 2 or not parts[0].isdigit():
            continue
        index, name = int(parts[0]), parts[1].strip()
        path = parts[2].strip() if len(parts) > 2 else ""
        m = _USB.search(path)
        usb = f"{m.group(1).lower()}:{m.group(2).lower()}" if m else None
        out.append({"index": index, "name": name, "usb_id": usb, "elp": usb == ELP_USB_ID})
    return out


def list_video_devices(timeout_s=20):
    """Every video input device DirectShow knows, as dicts with index, name,
    usb_id (or None) and elp. Raises RuntimeError if the list cannot be read:
    an unknown camera is not assumed to be the right one."""
    if sys.platform != "win32":
        raise RuntimeError("camera identification needs DirectShow (Windows)")
    script = base64.b64encode(_PS_LIST.encode("utf-16-le")).decode("ascii")
    try:
        r = subprocess.run(
            ["powershell.exe", "-NoProfile", "-NonInteractive", "-EncodedCommand", script],
            capture_output=True, text=True, timeout=timeout_s,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    except (OSError, subprocess.TimeoutExpired) as e:
        raise RuntimeError(f"cannot list cameras: {e}") from e
    if r.returncode != 0:
        raise RuntimeError(f"cannot list cameras: {r.stderr.strip()[:300]}")
    return parse_device_list(r.stdout)


def describe(device):
    if device is None:
        return "no device"
    usb = f"usb {device['usb_id']}" if device.get("usb_id") else "no usb id"
    label = f"{ELP_LABEL} " if device.get("elp") else ""
    return f"{label}'{device['name']}' ({usb})"


def check_is_elp(index, devices):
    """The device at [index] if it is the ELP; otherwise RuntimeError saying
    what is there instead and where the ELP is, if it is plugged in."""
    here = next((d for d in devices if d["index"] == index), None)
    if here is not None and here["elp"]:
        return here
    elp = next((d for d in devices if d["elp"]), None)
    where = (f"The ELP is camera {elp['index']}." if elp else
             f"The ELP (usb {ELP_USB_ID}) is not plugged in.")
    what = f"camera {index} is {describe(here)}" if here else f"there is no camera {index}"
    raise RuntimeError(
        f"Refusing to start: {what}, not the ELP. Distances use the ELP's "
        f"calibrated focal length, so any other camera would give wrong distances "
        f"with nothing on screen to show it. {where}")
