"""ESC-50 class table and the Hearing Sense kinds the alert test expects for each class.

Shared by select_clips.py, play_clips.py and ../analyze_alert_test.py. Standard library only.
File names of ESC-50 clips are `<fold>-<source>-<take>-<class>.wav`; the class code is the
last field. An ESC-50 folder has `meta/esc50.csv` and `audio/*.wav` (dataset not in Git;
`docs/research/AUDIO_MODEL_COMPARISON.md` records the archive, 646 MB).
"""
import re

CLASSES = {
    0: "dog", 1: "rooster", 2: "pig", 3: "cow", 4: "frog", 5: "cat", 6: "hen", 7: "insects", 8: "sheep", 9: "crow",
    10: "rain", 11: "sea_waves", 12: "crackling_fire", 13: "crickets", 14: "chirping_birds", 15: "water_drops",
    16: "wind", 17: "pouring_water", 18: "toilet_flush", 19: "thunderstorm",
    20: "crying_baby", 21: "sneezing", 22: "clapping", 23: "breathing", 24: "coughing", 25: "footsteps",
    26: "laughing", 27: "brushing_teeth", 28: "snoring", 29: "drinking_sipping",
    30: "door_wood_knock", 31: "mouse_click", 32: "keyboard_typing", 33: "door_wood_creaks", 34: "can_opening",
    35: "washing_machine", 36: "vacuum_cleaner", 37: "clock_alarm", 38: "clock_tick", 39: "glass_breaking",
    40: "helicopter", 41: "chainsaw", 42: "siren", 43: "car_horn", 44: "engine", 45: "train", 46: "church_bells",
    47: "airplane", 48: "fireworks", 49: "hand_saw",
}
CODE = {name: code for code, name in CLASSES.items()}

# ESC-50 class → the Hearing Sense kind title that counts as "recognized as the right kind"
# (`SoundTaxonomy`), and the attention priority the default Balanced mode gives it
# (`AttentionPolicy`): urgent and high episodes request a prominent presentation (an alert).
ALERT_CLASSES = {
    "siren": ("Siren", "urgent"),
    "car_horn": ("Horn", "high"),
    "clock_alarm": ("Alarm", "high"),
    "glass_breaking": ("Breaking glass", "high"),
    "door_wood_knock": ("Door or knock", "high"),
}
# Negative classes used by the Window 10 clip set: an icon at most, never an alert.
NEGATIVE_CLASSES = ["rain", "keyboard_typing", "footsteps", "sneezing", "door_wood_creaks", "crying_baby",
                    "dog", "cat", "washing_machine", "vacuum_cleaner"]
# Kind titles an icon-only class may show (informational; anything else is recorded, not failed).
ICON_TITLES = {"dog": "Dog", "cat": "Cat", "rain": "Rain", "keyboard_typing": "Typing or writing",
               "footsteps": "Footsteps", "sneezing": "Sneeze", "crying_baby": "Crying",
               "door_wood_creaks": "Door", "washing_machine": "Appliance", "vacuum_cleaner": "Appliance"}

_NAME = re.compile(r"^(\d)-(\d+)-([A-Z])-(\d+)\.wav$")


def parse_name(file_name):
    """(fold, source, take, class_name) of an ESC-50 file name, or None."""
    m = _NAME.match(file_name)
    if not m:
        return None
    return int(m.group(1)), m.group(2), m.group(3), CLASSES.get(int(m.group(4)), f"class_{m.group(4)}")


def class_of(file_name):
    parsed = parse_name(file_name)
    return parsed[3] if parsed else None


def expected(file_name):
    """'alert' for an alert-worthy class, 'icon' for anything else ESC-50, None if not ESC-50."""
    name = class_of(file_name)
    if name is None:
        return None
    return "alert" if name in ALERT_CLASSES else "icon"
