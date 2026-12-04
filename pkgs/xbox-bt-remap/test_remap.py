#!/usr/bin/env python3
"""Unit tests for the Xbox Bluetooth button and axis translation."""

import unittest

from evdev import ecodes

import xbox_bt_remap as remap


# Codes measured on the raw device, in the order the buttons appear on the pad.
PHYSICAL = {
    "A": 0x130,
    "B": 0x131,
    "X": 0x132,
    "Y": 0x133,
    "LB": 0x134,
    "RB": 0x135,
    "View": 0x136,
    "Menu": 0x137,
    "LS": 0x138,
    "RS": 0x139,
}

# What the virtual device must expose, in ascending code order: the indices the
# SDL mapping of the consumers assigns to each button.
EXPECTED_FRAME = [*range(0x130, 0x13F), ecodes.BTN_TRIGGER_HAPPY1]

HID_GENERIC_AXES = [
    ecodes.ABS_X,
    ecodes.ABS_Y,
    ecodes.ABS_Z,
    ecodes.ABS_RZ,
    ecodes.ABS_GAS,
    ecodes.ABS_BRAKE,
]


class ButtonLayoutTest(unittest.TestCase):
    def test_every_physical_button_lands_on_its_own_index(self):
        # index the consumer calls by name -> (physical button, expected index)
        expected = {
            "A": 1,
            "B": 0,
            "X": 4,
            "Y": 3,
            "LB": 6,
            "RB": 7,
            "Menu": 11,
            "LS": 13,
            "RS": 14,
            "View": 15,
        }
        frame = remap.virtual_key_codes(PHYSICAL.values())
        self.assertEqual(frame, EXPECTED_FRAME)
        for name, index in expected.items():
            target = remap.target_for(PHYSICAL[name])
            self.assertEqual(frame.index(target), index, name)

    def test_buttons_the_pad_lacks_hold_their_index(self):
        frame = remap.virtual_key_codes(PHYSICAL.values())
        for index in (2, 5, 8, 9, 10, 12):
            self.assertNotIn(frame[index], [remap.target_for(c) for c in PHYSICAL.values()])

    def test_keys_that_are_not_buttons_are_dropped(self):
        # hid-generic also exposes KEY_BACK (0x9e) on the node. Forwarding it
        # made it the lowest code, so it took index 0 and shifted every index.
        self.assertIsNone(remap.target_for(0x9E))


class AxisMapTest(unittest.TestCase):
    def test_axes_land_on_the_indexes_the_emulator_captures(self):
        # Controls dialog: ZL = axis 3, ZR = axis 2, right stick on 5 (X) and 4 (Y).
        self.assertEqual(remap.axis_target(ecodes.ABS_RZ), ecodes.ABS_Z)  # RT -> 2
        self.assertEqual(remap.axis_target(ecodes.ABS_Z), ecodes.ABS_RX)  # LT -> 3
        self.assertEqual(remap.axis_target(ecodes.ABS_GAS), ecodes.ABS_RZ)  # right X -> 5
        self.assertEqual(remap.axis_target(ecodes.ABS_BRAKE), ecodes.ABS_RY)  # right Y -> 4

    def test_left_stick_is_untouched(self):
        for code in (ecodes.ABS_X, ecodes.ABS_Y):
            self.assertEqual(remap.axis_target(code), code)

    def test_virtual_axes_are_published_in_index_order(self):
        codes = remap.virtual_axis_codes(HID_GENERIC_AXES)
        self.assertEqual(
            codes, [ecodes.ABS_X, ecodes.ABS_Y, ecodes.ABS_Z, ecodes.ABS_RX, ecodes.ABS_RY, ecodes.ABS_RZ]
        )


if __name__ == "__main__":
    unittest.main()
