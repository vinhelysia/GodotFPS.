"""Atlas coordinates shared by the Blender mesh builder and the texture painter."""

from pathlib import Path

SOURCE = Path(__file__).resolve().parent
EXPORT = SOURCE.parents[1] / "Environment" / "TownFirstWinter"
TEXTURES = EXPORT / "Textures"
SHEET = 2048
CELL = 128

ATLAS_ASSETS = (
    "TicketOffice", "StationFascia", "PlatformCanopy", "PassengerBench",
    "NoticeBoard", "HornSpeaker", "StationClock", "PlatformSlab",
    "RailPanel", "BufferStop", "YardLamp", "WaterTower",
    "EvacueeLuggage", "ForecourtPaving", "PlatformSign", "PlatformRamp",
)
ASSETS = ATLAS_ASSETS + ("SnowWindrow", "BootTrail")

# Base sRGB, perceptual roughness and metallic. Atlas columns belong to assets.
SURFACES = {
    "teal": ((74, 128, 125), 0.56, 0.12),
    "blue": ((54, 79, 100), 0.63, 0.12),
    "cream": ((209, 194, 151), 0.68, 0.05),
    "steel": ((76, 82, 83), 0.70, 0.62),
    "zinc": ((147, 155, 154), 0.46, 0.76),
    "red": ((150, 70, 49), 0.69, 0.08),
    "wood": ((150, 109, 68), 0.84, 0.0),
    "brick": ((146, 100, 78), 0.9, 0.0),
    "concrete": ((164, 165, 153), 0.86, 0.0),
    "snow": ((209, 218, 218), 0.84, 0.0),
    "hide": ((113, 80, 51), 0.71, 0.0),
    "ochre": ((203, 159, 75), 0.68, 0.1),
    "ballast": ((95, 98, 93), 0.94, 0.0),
    "asphalt": ((119, 125, 120), 0.8, 0.0),
    "linen": ((155, 150, 117), 0.93, 0.0),
    "dark": ((49, 57, 58), 0.77, 0.08),
}

# x, y from upper left, width, height. Printed faces sample inside the padding.
PRINTS = {
    "station": (12, 12, 1416, 224), "ticket": (1448, 12, 588, 224),
    "timetable": (12, 258, 780, 650), "missing": (812, 258, 384, 516),
    "clock": (1216, 258, 468, 468), "platform": (1704, 258, 332, 190),
    "arrow": (1216, 748, 820, 158), "staff": (812, 792, 384, 112),
    "news": (12, 932, 410, 480), "register": (442, 932, 468, 286),
    "blanket": (932, 932, 440, 214), "plate": (1396, 932, 640, 136),
}

FINISHES = {"clean": (1471, 3), "used": (5209, 12), "worn": (8399, 25)}
