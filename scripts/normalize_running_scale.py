#!/usr/bin/env python3
"""Normalize existing running frames to their horse's idle visual height."""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from pathlib import Path

from PIL import Image

from assemble_horse_frames import remove_tiny_components, save_contact_sheet


RUN_MAX_WIDTH = 390
FRAME_COUNT = 8


@dataclass(frozen=True)
class ScaleReport:
    horse_id: str
    idle_height: int
    old_run_height: int
    new_run_height: int
    scale: float
    changed: bool


def visible_bounds(image: Image.Image, path: Path) -> tuple[int, int, int, int]:
    bounds = image.getchannel("A").getbbox()
    if bounds is None:
        raise ValueError(f"Frame contains no visible pixels: {path}")
    return bounds


def frame_paths(frames_dir: Path, state: str) -> list[Path]:
    paths = [frames_dir / state / f"{state}_{index:02d}.png" for index in range(FRAME_COUNT)]
    missing = [path for path in paths if not path.is_file()]
    if missing:
        joined = ", ".join(str(path) for path in missing)
        raise FileNotFoundError(f"Missing animation frames: {joined}")
    return paths


def max_visible_size(paths: list[Path]) -> tuple[int, int]:
    sizes = []
    for path in paths:
        image = Image.open(path).convert("RGBA")
        left, top, right, bottom = visible_bounds(image, path)
        sizes.append((right - left, bottom - top))
    return max(width for width, _ in sizes), max(height for _, height in sizes)


def scaled_frame(image: Image.Image, path: Path, scale: float) -> Image.Image:
    left, top, right, bottom = visible_bounds(image, path)
    sprite = image.crop((left, top, right, bottom))
    size = (
        max(1, round(sprite.width * scale)),
        max(1, round(sprite.height * scale)),
    )
    sprite = sprite.resize(size, Image.Resampling.NEAREST)

    # Preserve each pose's horizontal registration and grounded/bobbing
    # baseline while changing only its visual scale.
    center_x = (left + right) / 2
    x = round(center_x - sprite.width / 2)
    y = bottom - sprite.height
    if x < 0 or y < 0 or x + sprite.width > image.width or y + sprite.height > image.height:
        raise ValueError(
            f"Scaled sprite would leave the {image.width}x{image.height} canvas: {path}"
        )

    output = Image.new("RGBA", image.size, (0, 0, 0, 0))
    output.alpha_composite(sprite, (x, y))
    return output


def normalize_horse(horse_dir: Path, *, dry_run: bool = False) -> ScaleReport:
    frames_dir = horse_dir / "frames"
    idle_paths = frame_paths(frames_dir, "idle")
    run_paths = frame_paths(frames_dir, "run")
    idle_width, idle_height = max_visible_size(idle_paths)
    run_width, run_height = max_visible_size(run_paths)

    scale = min(idle_height / run_height, RUN_MAX_WIDTH / run_width)
    changed = scale > 1.001
    if changed and not dry_run:
        left_dir = frames_dir / "run_left"
        left_dir.mkdir(parents=True, exist_ok=True)
        for index, path in enumerate(run_paths):
            source = Image.open(path).convert("RGBA")
            output = remove_tiny_components(
                scaled_frame(source, path, scale),
                minimum_pixels=64,
            )
            output.save(path, optimize=True)
            output.transpose(Image.Transpose.FLIP_LEFT_RIGHT).save(
                left_dir / f"run_left_{index:02d}.png",
                optimize=True,
            )
        save_contact_sheet(frames_dir)

    if changed and not dry_run:
        _, new_run_height = max_visible_size(run_paths)
    elif changed:
        new_run_height = round(run_height * scale)
    else:
        new_run_height = run_height
    return ScaleReport(
        horse_id=horse_dir.name,
        idle_height=idle_height,
        old_run_height=run_height,
        new_run_height=new_run_height,
        scale=scale,
        changed=changed,
    )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "horse_dirs",
        nargs="+",
        type=Path,
        help="One or more horse asset directories containing a frames folder.",
    )
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    for horse_dir in args.horse_dirs:
        report = normalize_horse(horse_dir, dry_run=args.dry_run)
        status = "would-change" if args.dry_run and report.changed else "changed" if report.changed else "unchanged"
        print(
            f"{report.horse_id}: {status}; idle={report.idle_height}px; "
            f"run={report.old_run_height}px; target={report.new_run_height}px; "
            f"scale={report.scale:.6f}"
        )


if __name__ == "__main__":
    main()
