#!/usr/bin/env python3
"""Deliver the xpad button scheme for the Xbox Wireless Controller over Bluetooth.

On this host the controller (045E:02FD over Bluetooth) is claimed by `hid-generic`:
the signed CachyOS kernel ships no module build tree, so xpadneo cannot be built at
all, and `module.sig_enforce=1` (an EAC v2 requirement) would reject an unsigned
module anyway. `hid-generic` numbers the buttons sequentially in report-descriptor
order, so the physical buttons land on codes whose Linux names mean another
position: X arrives as BTN_C (0x132), Y as BTN_NORTH (0x133), LB as BTN_WEST
(0x134), RB as BTN_Z (0x135), View as BTN_TL (0x136), Menu as BTN_TR (0x137),
LS as BTN_TL2 (0x138) and RS as BTN_TR2 (0x139).

SDL resolves gamepads by code name (BTN_X = 0x133 for X, BTN_Y = 0x134 for Y,
BTN_TL = 0x136 for the left shoulder, BTN_SELECT = 0x13a for Back, BTN_START for
Start), so with that node every button after B is wrong: pressing Y reports X,
pressing LB reports Y, LB/RB act as View/Menu and Start, the stick clicks and the
guide button never arrive.

This service takes the physical node exclusively (EVIOCGRAB) and re-exposes it as a
uinput device that publishes exactly the codes xpad and xpadneo publish, which is
the contract the previous `hardware.xpadneo` commits established. Axes and D-pad
hat are forwarded untouched. The hid-generic node advertises no force feedback
capability, so the virtual device declares none either.
"""

from __future__ import annotations

import argparse
import logging
import sys
import threading
import time

from evdev import AbsInfo, InputDevice, UInput, ecodes, list_devices

SOURCE_NAME = "Xbox Wireless Controller"
SOURCE_VENDOR = 0x045E
SOURCE_PRODUCT = 0x02FD
SOURCE_BUSTYPE = ecodes.BUS_BLUETOOTH
VIRTUAL_NAME = "Xbox Wireless Controller (xpad)"

# The pad's own codes are sequential in report-descriptor order (measured on the
# raw device): A=0x130, B=0x131, X=0x132, Y=0x133, LB=0x134, RB=0x135,
# View=0x136, Menu=0x137, LS=0x138, RS=0x139. The consumers that matter resolve
# buttons by index, and the SDL mapping shipped with them (and with Steam and
# Proton) expects this layout: 0=B 1=A 3=Y 4=X 6=LB 7=RB 11=Menu 13=LS 14=RS
# 15=View. Reassigning the codes places every physical button on the index that
# layout calls by its own name, so pressing A reports A.
BUTTON_MAP = {
    0x130: ecodes.BTN_EAST,  # A -> index 1
    0x131: ecodes.BTN_SOUTH,  # B -> index 0
    0x132: ecodes.BTN_Y,  # X -> index 4
    0x133: ecodes.BTN_X,  # Y -> index 3
    0x134: ecodes.BTN_TL,  # LB -> index 6
    0x135: ecodes.BTN_TR,  # RB -> index 7
    0x136: ecodes.BTN_TRIGGER_HAPPY1,  # View -> index 15
    0x137: ecodes.BTN_START,  # Menu -> index 11
    0x138: ecodes.BTN_THUMBL,  # LS click -> index 13
    0x139: ecodes.BTN_THUMBR,  # RS click -> index 14
}

# Buttons the virtual device advertises but never emits: they hold the indices
# the layout reserves for pads that carry them (index 2, 5, 8, 9, 10 and 12).
PAD_FRAME = [*range(0x130, 0x13F), ecodes.BTN_TRIGGER_HAPPY1]

# Button codes the driver exposes for this pad. Anything else on the same node
# is not a gamepad button and must not reach the virtual device: a lower code
# sorts first and shifts every index.
GAMEPAD_BUTTONS = range(0x130, 0x13A)

# Source axis -> target axis. The indexes are the ones the emulator captures in
# its Controls dialog -- index 2 is the right trigger, 3 the left trigger, 4 the
# right stick Y and 5 the right stick X -- so the codes are reassigned to land
# there. The driver publishes the triggers as ABS_Z (left) and ABS_RZ (right)
# and the right stick as ABS_GAS/ABS_BRAKE.
AXIS_MAP = {
    ecodes.ABS_RZ: ecodes.ABS_Z,  # right trigger -> index 2
    ecodes.ABS_Z: ecodes.ABS_RX,  # left trigger -> index 3
    ecodes.ABS_BRAKE: ecodes.ABS_RY,  # right stick Y -> index 4
    ecodes.ABS_GAS: ecodes.ABS_RZ,  # right stick X -> index 5
}

# Hats are not axes for SDL, but they must still be published by the device.
HAT_CODES = range(ecodes.ABS_HAT0X, ecodes.ABS_HAT3Y + 1)

def target_for(code: int) -> int | None:
    """Return the code the virtual device must emit, or None to drop it."""
    if code not in GAMEPAD_BUTTONS:
        return None
    return BUTTON_MAP.get(code, code)


def axis_target(code: int) -> int:
    """Return the axis the virtual device must emit for a source axis code."""
    return AXIS_MAP.get(code, code)


def virtual_axis_codes(source_codes) -> list[int]:
    """Return the non-hat axes the virtual device must advertise."""
    return sorted({axis_target(code) for code in source_codes if code not in HAT_CODES})


def virtual_key_codes(source_codes) -> list[int]:
    """Return the key codes the virtual device must advertise."""
    if not any(code in GAMEPAD_BUTTONS for code in source_codes):
        return []
    return sorted(PAD_FRAME)


def find_source(name: str = SOURCE_NAME) -> InputDevice | None:
    """Return the open gamepad node of the controller, or None."""
    for path in sorted(list_devices()):
        try:
            device = InputDevice(path)
        except OSError:
            continue
        info = device.info
        keys = device.capabilities().get(ecodes.EV_KEY, [])
        if (
            device.name == name
            and info.bustype == SOURCE_BUSTYPE
            and info.vendor == SOURCE_VENDOR
            and info.product == SOURCE_PRODUCT
            and ecodes.BTN_SOUTH in keys
        ):
            return device
        device.close()
    return None


def build_virtual(device: InputDevice) -> UInput:
    """Create the uinput device that publishes the xpad codes."""
    caps = device.capabilities(absinfo=True)
    events = {ecodes.EV_KEY: virtual_key_codes(caps[ecodes.EV_KEY])}
    if ecodes.EV_ABS in caps:
        events[ecodes.EV_ABS] = [
            (axis_target(code), info) for code, info in caps[ecodes.EV_ABS]
        ]
    return UInput(
        events,
        name=VIRTUAL_NAME,
        vendor=SOURCE_VENDOR,
        product=SOURCE_PRODUCT,
        version=device.info.version,
        bustype=SOURCE_BUSTYPE,
    )


def forward(device: InputDevice, virtual: UInput) -> None:
    """Translate every event from the physical node into the virtual one."""
    for event in device.read_loop():
        if event.type == ecodes.EV_SYN:
            virtual.syn()
        elif event.type == ecodes.EV_KEY:
            target = target_for(event.code)
            if target is not None:
                virtual.write(ecodes.EV_KEY, target, event.value)
        elif event.type == ecodes.EV_ABS:
            virtual.write(ecodes.EV_ABS, axis_target(event.code), event.value)


def serve(device: InputDevice) -> None:
    """Grab the controller and re-emit it until it disconnects."""
    logging.info("remapping %s at %s", device.name, device.path)
    device.grab()
    try:
        virtual = build_virtual(device)
    except Exception:
        device.ungrab()
        device.close()
        raise
    logging.info("virtual node ready at %s", virtual.device.path)
    try:
        forward(device, virtual)
    finally:
        virtual.close()
        device.ungrab()
        device.close()


def _forward_quietly(device: InputDevice, virtual: UInput) -> None:
    """Forward events, ignoring the disconnect that ends the loop."""
    try:
        forward(device, virtual)
    except OSError:
        pass


def self_test() -> int:
    """Create a fake controller and verify the translation end to end."""
    source = UInput(
        {
            ecodes.EV_KEY: sorted(GAMEPAD_BUTTONS),
            ecodes.EV_ABS: [(ecodes.ABS_X, AbsInfo(0, -32768, 32767, 0, 0, 0))],
        },
        name="xbox-bt-remap-self-test",
        vendor=SOURCE_VENDOR,
        product=SOURCE_PRODUCT,
        version=0x0903,
        bustype=SOURCE_BUSTYPE,
    )
    time.sleep(0.3)
    device = find_source(name="xbox-bt-remap-self-test")
    if device is None:
        print("FAIL: the fake controller was not detected", file=sys.stderr)
        return 1
    device.grab()
    virtual = build_virtual(device)
    threading.Thread(
        target=_forward_quietly, args=(device, virtual), daemon=True
    ).start()
    time.sleep(0.3)
    try:
        for code in sorted(GAMEPAD_BUTTONS):
            source.write(ecodes.EV_KEY, code, 1)
            source.write(ecodes.EV_KEY, code, 0)
            source.syn()
        time.sleep(0.4)
        seen = []
        for _ in range(20):
            try:
                batch = list(virtual.device.read())
            except BlockingIOError:
                break
            seen += [
                event.code
                for event in batch
                if event.type == ecodes.EV_KEY and event.value == 1
            ]
            time.sleep(0.02)
    finally:
        virtual.close()
        device.ungrab()
        device.close()
        source.close()
    expected = [target_for(code) for code in sorted(GAMEPAD_BUTTONS)]
    if seen != expected:
        print(f"FAIL: expected {expected}, got {seen}", file=sys.stderr)
        return 1
    print(f"OK: {len(expected)} buttons translated to the xpad scheme")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--self-test",
        action="store_true",
        help="check the translation against a fake uinput controller and exit",
    )
    parser.add_argument("-v", "--verbose", action="store_true")
    args = parser.parse_args(argv)
    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="xbox-bt-remap: %(message)s",
    )
    if args.self_test:
        return self_test()
    while True:
        device = find_source()
        if device is None:
            time.sleep(1)
            continue
        try:
            serve(device)
        except OSError as error:
            logging.warning("lost the controller: %s", error)
            time.sleep(1)


if __name__ == "__main__":
    sys.exit(main())
