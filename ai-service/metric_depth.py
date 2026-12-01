"""Distances in meters from a metric Depth Anything V2 checkpoint.

Only used when the configured depth model declares
``depth_estimation_type: metric`` in its config.json (for example
Depth-Anything-V2-Metric-Indoor-Small). The values are monocular estimates
for a phone camera, not measurements: they are rounded to 0.1 m and the
assistant always speaks them as "about". MMDB_DEPTH_SCALE (default 1.0)
corrects a camera-specific scale error once it has been measured.
"""

from __future__ import annotations

import json
import os
from pathlib import Path

import numpy as np

# The walker's way ahead: the middle 40 % of the width. Only the upper part
# of the view counts for walls: the lower part of a phone image held at
# chest height is floor close to the feet, which is not an obstacle (on the
# TECNO the floor was announced as a wall at 0.5 m).
_AHEAD_COLUMNS = (0.30, 0.70)
_SURFACE_TOP = 0.10
_SURFACE_BOTTOM = 0.65
_BAND = 0.05
_SIDE_ROWS = (0.10, 0.65)
# Wall check at a distance: only the upper view (above the horizon with the
# phone at chest height). From 2 m the lower rows of the main region show
# floor in front of the wall, which is closer, so the main check accepted a
# wall only when it filled the view at about 0.8 m (TECNO, 2026-12-02).
_WALL_ROWS = (0.10, 0.45)


def depth_scale() -> float:
    try:
        value = float(os.getenv("MMDB_DEPTH_SCALE", "1.0"))
    except ValueError:
        return 1.0
    return value if 0.3 <= value <= 3.0 else 1.0


def is_metric_model(model_path: Path | None) -> bool:
    if model_path is None:
        return False
    try:
        config = json.loads((model_path / "config.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return False
    return str(config.get("depth_estimation_type", "")).lower() == "metric"


def _region(
    depth: np.ndarray, columns: tuple[float, float], rows: tuple[float, float]
) -> np.ndarray:
    height, width = depth.shape
    left = int(columns[0] * width)
    right = max(left + 1, int(columns[1] * width))
    top = int(rows[0] * height)
    bottom = max(top + 1, int(rows[1] * height))
    values = depth[top:bottom, left:right]
    return values[np.isfinite(values) & (values > 0)]


def _rounded(value: float) -> float:
    return round(float(value) * depth_scale(), 1)


def distances_for_boxes(depth: np.ndarray, boxes: list[dict]) -> list[float | None]:
    """Distance to the nearer part of each box (20th percentile of its
    central area, so background showing around the object is ignored)."""
    if depth.ndim != 2 or depth.size == 0:
        return [None] * len(boxes)
    results: list[float | None] = []
    for box in boxes:
        left, right = float(box["left"]), float(box["right"])
        top, bottom = float(box["top"]), float(box["bottom"])
        inset_x = (right - left) * 0.2
        inset_y = (bottom - top) * 0.2
        values = _region(
            depth, (left + inset_x, right - inset_x), (top + inset_y, bottom - inset_y)
        )
        results.append(_rounded(np.percentile(values, 20)) if values.size >= 4 else None)
    return results


def path_summary(depth: np.ndarray) -> dict | None:
    """The surface straight ahead, in meters.

    The upper view ahead is cut into horizontal bands. A wall or closed door
    keeps about the same depth from band to band (``aheadVertical``); floor
    gets steadily farther towards the top. ``aheadM`` is the nearest band,
    ``aheadSurface`` the share of the upper view within 0.3 m of it (near 1
    when one surface fills the view).
    """
    if depth.ndim != 2 or depth.size == 0:
        return None
    bands = []
    top = _SURFACE_TOP
    while top < _SURFACE_BOTTOM - 1e-9:
        values = _region(depth, _AHEAD_COLUMNS, (top, top + _BAND))
        if values.size >= 4:
            # 20th percentile: something covering a fifth of the way ahead
            # (a pole, a chair) counts, not only surfaces filling the band.
            bands.append(float(np.percentile(values, 20)))
        top += _BAND
    if len(bands) < 6:
        return None
    nearest = min(bands)
    spread = max(bands) - nearest
    vertical = spread <= max(0.25, 0.2 * nearest)
    ahead = _region(depth, _AHEAD_COLUMNS, (_SURFACE_TOP, _SURFACE_BOTTOM))
    surface = float(np.mean(np.abs(ahead - nearest) <= 0.3)) if ahead.size else 0.0
    wall = _upper_wall(depth)
    left = _region(depth, (0.0, _AHEAD_COLUMNS[0]), _SIDE_ROWS)
    right = _region(depth, (_AHEAD_COLUMNS[1], 1.0), _SIDE_ROWS)
    return {
        "unit": "meters",
        "aheadM": _rounded(nearest),
        "aheadSurface": round(surface, 2),
        "aheadVertical": bool(vertical),
        **wall,
        "leftM": _rounded(np.percentile(left, 10)) if left.size >= 16 else None,
        "rightM": _rounded(np.percentile(right, 10)) if right.size >= 16 else None,
    }


def proximity_rank(distance: float | None) -> str:
    if distance is None:
        return "unknown"
    if distance < 1.5:
        return "near"
    if distance < 3.5:
        return "mid"
    return "far"


def _upper_wall(depth: np.ndarray) -> dict:
    """The same flat-surface test on the upper view only, with a tolerance
    that grows with distance (depth estimates get coarser farther away)."""
    bands = []
    top = _WALL_ROWS[0]
    while top < _WALL_ROWS[1] - 1e-9:
        values = _region(depth, _AHEAD_COLUMNS, (top, top + _BAND))
        if values.size >= 4:
            bands.append(float(np.median(values)))
        top += _BAND
    if len(bands) < 4:
        return {}
    nearest = min(bands)
    tolerance = max(0.3, 0.15 * nearest)
    region = _region(depth, _AHEAD_COLUMNS, _WALL_ROWS)
    surface = float(np.mean(np.abs(region - nearest) <= tolerance)) if region.size else 0.0
    return {
        "wallM": _rounded(nearest),
        "wallSurface": round(surface, 2),
        "wallVertical": bool(max(bands) - nearest <= tolerance),
    }

