"""Relative-depth association helpers with no physical-distance claims."""

from __future__ import annotations

import numpy as np


def relative_proximity_for_boxes(
    depth: np.ndarray,
    boxes: list[dict],
) -> list[str]:
    """Rank box regions as near/mid/far from an inverse relative-depth map.

    Depth Anything V2 produces scene-relative values. This function deliberately
    returns coarse ranks and never meters. Rankings are useful only within the
    current frame and must not be compared between cameras or scenes.
    """
    if depth.ndim != 2 or depth.size == 0 or not np.isfinite(depth).any():
        return ["unknown"] * len(boxes)

    height, width = depth.shape
    finite = depth[np.isfinite(depth)]
    lower, upper = np.percentile(finite, [20, 80])
    if upper - lower < 1e-9:
        return ["unknown"] * len(boxes)

    results: list[str] = []
    for box in boxes:
        left = max(0, min(width - 1, int(float(box["left"]) * width)))
        top = max(0, min(height - 1, int(float(box["top"]) * height)))
        right = max(left + 1, min(width, int(np.ceil(float(box["right"]) * width))))
        bottom = max(top + 1, min(height, int(np.ceil(float(box["bottom"]) * height))))
        region = depth[top:bottom, left:right]
        values = region[np.isfinite(region)]
        if values.size == 0:
            results.append("unknown")
            continue
        score = float(np.median(values))
        if score >= upper:
            results.append("near")
        elif score <= lower:
            results.append("far")
        else:
            results.append("mid")
    return results
