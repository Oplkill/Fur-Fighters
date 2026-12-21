"""Playable scene categories as encoded in the source navigation index."""

from enum import Enum


class SceneMode(str, Enum):
    LEVEL = "LEVEL"
    HUB = "SELECT"
    BOSS = "BOSS"
    ARENA = "DMATCH"


CAMPAIGN_MODES = frozenset((SceneMode.LEVEL, SceneMode.HUB, SceneMode.BOSS))
PLAYABLE_MODES = CAMPAIGN_MODES | {SceneMode.ARENA}
