#!/usr/bin/env python3
"""Re-emit the GameSir G7 HE L4 paddle as F14 without grabbing the gamepad."""

import glob
import logging
import os
import time

from evdev import InputDevice, UInput, ecodes


BY_ID_DIR = "/dev/input/by-id"
EVENT_DIR = "/dev/input"
VENDOR_GAMESIR = 0x3537

# El fabricante antepone su nombre y el serial al nodo by-id y eso varía
# entre unidades y firmwares (antes `usb-3537_...`, ahora
# `usb-Guangzhou_Chicken_Run_..._0000EF3C...-event-joystick`). Lo estable
# es el nombre del mando y el sufijo `-event-joystick`, así que el nodo se
# descubre por patrón en vez de usar una ruta fija.

# El paddle L4 llega como BTN_WEST (código 308) en la interfaz de gamepad.
# R4 no emite ningún evento en este firmware, así que todavía no se puede
# mapear. Mantén el mapa aquí para añadirlo cuando aparezca.
BUTTON_TO_KEY = {
    308: ecodes.KEY_F14,
}

# udev clasifica como ID_INPUT_KEYBOARD solo si el dispositivo anuncia un
# rango de teclas de teclado, no una tecla alta aislada. Sin esto, niri puede
# ignorar el F14 aunque el evento llegue al kernel.
KEYBOARD_KEYS = list(range(ecodes.KEY_ESC, ecodes.KEY_D + 1)) + [
    ecodes.KEY_F14,
]


def find_gamepad(by_id_dir=BY_ID_DIR, event_dir=EVENT_DIR):
    """Devuelve el nodo event del GameSir G7 HE o None si no está."""
    matches = sorted(glob.glob(os.path.join(by_id_dir, "*GameSir*event-joystick")))
    if matches:
        return matches[0]
    # Sin by-id: el pad real es el único 3537 con ejes (el virtual
    # gamesir-g7-extra-keys copia vendor/product pero no anuncia EV_ABS).
    for node in sorted(glob.glob(os.path.join(event_dir, "event*"))):
        try:
            device = InputDevice(node)
        except OSError:
            continue
        if device.info.vendor == VENDOR_GAMESIR and ecodes.EV_ABS in device.capabilities():
            return node
    return None


# Espera máxima entre reintentos cuando el mando está ausente: con level
# INFO (el del servicio) solo se ve la primera línea; el resto es debug.
MAX_WAIT_DELAY = 30


def open_gamepad():
    delay = 2
    announced = False
    while True:
        path = find_gamepad()
        if path is not None:
            try:
                device = InputDevice(path)
                logging.info("listening on %s", device.path)
                return device
            except OSError as error:
                logging.warning("found %s but cannot open: %s", path, error)
        if not announced:
            logging.info("G7 HE gamepad not present, waiting quietly")
            announced = True
        else:
            logging.debug("still waiting for G7 HE gamepad")
        time.sleep(delay)
        delay = min(delay * 2, MAX_WAIT_DELAY)


def main():
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    keys = sorted(set(BUTTON_TO_KEY.values()))

    with UInput(
        {ecodes.EV_KEY: sorted(set(keys + KEYBOARD_KEYS))},
        name="gamesir-g7-extra-keys",
        vendor=0x3537,
        product=0x1082,
        version=1,
    ) as uinput:
        while True:
            device = open_gamepad()
            try:
                for event in device.read_loop():
                    if (
                        event.type != ecodes.EV_KEY
                        or event.value != 1
                        or event.code not in BUTTON_TO_KEY
                    ):
                        continue
                    key = BUTTON_TO_KEY[event.code]
                    uinput.write(ecodes.EV_KEY, key, 1)
                    uinput.syn()
                    uinput.write(ecodes.EV_KEY, key, 0)
                    uinput.syn()
                    logging.info("paddle %d -> F%d", event.code, key - ecodes.KEY_F13 + 13)
            except OSError as error:
                logging.warning("G7 HE gamepad interface disconnected: %s", error)
            finally:
                device.close()


if __name__ == "__main__":
    main()
