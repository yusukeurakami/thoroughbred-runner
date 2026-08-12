#!/usr/bin/env python3
"""Assemble app-ready animation frames from a transparent pixel-art horse."""

from __future__ import annotations

import argparse
from pathlib import Path

from PIL import Image, ImageDraw


CANVAS_SIZE = (475, 254)
GROUND_Y = 230
TARGET_BOX = (330, 205)
# Running poses are wider than idle poses, but they should keep the same visual
# height. A shorter height target causes a visible size pop when entering or
# leaving the running state.
RUN_BOX = (390, TARGET_BOX[1])
FRAME_COUNTS = {
    "idle": 8,
    "run": 8,
    "pet": 8,
    "eat": 8,
    "sleep": 4,
}


def harden_alpha(image: Image.Image) -> Image.Image:
    image = image.convert("RGBA")
    alpha = image.getchannel("A").point(lambda value: 255 if value >= 128 else 0)
    image.putalpha(alpha)
    return image


def remove_tiny_components(image: Image.Image, minimum_pixels: int = 64) -> Image.Image:
    image = image.copy()
    alpha = image.getchannel("A")
    pixels = alpha.load()
    visited: set[tuple[int, int]] = set()

    for y in range(alpha.height):
        for x in range(alpha.width):
            if pixels[x, y] == 0 or (x, y) in visited:
                continue

            component = []
            stack = [(x, y)]
            visited.add((x, y))
            while stack:
                current_x, current_y = stack.pop()
                component.append((current_x, current_y))
                for next_x, next_y in (
                    (current_x - 1, current_y),
                    (current_x + 1, current_y),
                    (current_x, current_y - 1),
                    (current_x, current_y + 1),
                ):
                    if not (0 <= next_x < alpha.width and 0 <= next_y < alpha.height):
                        continue
                    if pixels[next_x, next_y] == 0 or (next_x, next_y) in visited:
                        continue
                    visited.add((next_x, next_y))
                    stack.append((next_x, next_y))

            if len(component) < minimum_pixels:
                for component_x, component_y in component:
                    pixels[component_x, component_y] = 0

    image.putalpha(alpha)
    return image


def normalized_sprite(source: Image.Image) -> Image.Image:
    source = harden_alpha(source)
    bounds = source.getchannel("A").getbbox()
    if bounds is None:
        raise ValueError("Source image contains no visible pixels")

    source = source.crop(bounds)
    scale = min(TARGET_BOX[0] / source.width, TARGET_BOX[1] / source.height)
    size = (
        max(1, round(source.width * scale)),
        max(1, round(source.height * scale)),
    )
    return harden_alpha(source.resize(size, Image.Resampling.NEAREST))


def transformed_sprite(
    sprite: Image.Image,
    *,
    scale_x: float = 1.0,
    scale_y: float = 1.0,
) -> Image.Image:
    size = (
        max(1, round(sprite.width * scale_x)),
        max(1, round(sprite.height * scale_y)),
    )
    return harden_alpha(sprite.resize(size, Image.Resampling.NEAREST))


def place_sprite(
    sprite: Image.Image,
    *,
    x_shift: int = 0,
    y_shift: int = 0,
) -> Image.Image:
    frame = Image.new("RGBA", CANVAS_SIZE, (0, 0, 0, 0))
    x = (CANVAS_SIZE[0] - sprite.width) // 2 + x_shift
    y = GROUND_Y - sprite.height + y_shift
    frame.alpha_composite(sprite, (x, y))
    return frame


def draw_bitmap(
    draw: ImageDraw.ImageDraw,
    bitmap: tuple[str, ...],
    *,
    x: int,
    y: int,
    unit: int,
    color: tuple[int, int, int, int],
) -> None:
    for row, line in enumerate(bitmap):
        for column, pixel in enumerate(line):
            if pixel == "#":
                draw.rectangle(
                    (
                        x + column * unit,
                        y + row * unit,
                        x + (column + 1) * unit - 1,
                        y + (row + 1) * unit - 1,
                    ),
                    fill=color,
                )


def add_heart(frame: Image.Image, phase: int) -> None:
    if phase in (0, 7):
        return
    unit = 3 if phase in (1, 6) else 4
    bitmap = (
        ".##.##.",
        "#######",
        "#######",
        ".#####.",
        "..###..",
        "...#...",
    )
    draw_bitmap(
        ImageDraw.Draw(frame),
        bitmap,
        x=394 - unit * 3,
        y=24 + abs(4 - phase) * 2,
        unit=unit,
        color=(226, 52, 111, 255),
    )


def add_steak(frame: Image.Image, phase: int) -> None:
    draw = ImageDraw.Draw(frame)
    x = 389 + (2 if phase % 2 else 0)
    y = 183 + (1 if phase in (2, 3, 6, 7) else 0)
    outline = (
        (x + 4, y),
        (x + 49, y),
        (x + 62, y + 8),
        (x + 59, y + 25),
        (x + 48, y + 32),
        (x + 9, y + 30),
        (x, y + 20),
        (x, y + 8),
    )
    draw.polygon(outline, fill=(116, 56, 27, 255))
    draw.polygon(
        (
            (x + 7, y + 6),
            (x + 45, y + 5),
            (x + 55, y + 10),
            (x + 52, y + 23),
            (x + 43, y + 27),
            (x + 12, y + 25),
            (x + 5, y + 18),
        ),
        fill=(242, 99, 103, 255),
    )
    draw.rectangle((x + 13, y + 10, x + 20, y + 17), fill=(255, 154, 143, 255))
    draw.rectangle((x + 35, y + 16, x + 42, y + 23), fill=(255, 154, 143, 255))


def add_sleep_marks(frame: Image.Image, phase: int) -> None:
    color = (32, 41, 69, 255)
    z_bitmap = (
        "#####",
        "...##",
        "..##.",
        ".##..",
        "#####",
    )
    draw = ImageDraw.Draw(frame)
    draw_bitmap(draw, z_bitmap, x=385, y=39 - phase, unit=3, color=color)
    draw_bitmap(draw, z_bitmap, x=414, y=20 - phase, unit=2, color=color)


def make_frame(sprite: Image.Image, state: str, index: int) -> Image.Image:
    if state == "idle":
        bob = (2, 1, 0, 1, 2, 1, 0, 1)[index]
        frame = place_sprite(sprite, y_shift=bob)
    elif state == "run":
        bob = (8, 4, 0, 3, 8, 4, 0, 3)[index]
        x_shift = (-3, -1, 2, 1, -3, -1, 2, 1)[index]
        stretch = (0.93, 0.98, 1.04, 1.0, 0.93, 0.98, 1.04, 1.0)[index]
        running = transformed_sprite(sprite, scale_x=1.03, scale_y=stretch)
        frame = place_sprite(running, x_shift=x_shift, y_shift=bob)
    elif state == "pet":
        bob = (2, 1, 0, 0, 1, 2, 1, 1)[index]
        frame = place_sprite(sprite, y_shift=bob)
        add_heart(frame, index)
    elif state == "eat":
        lean = (0, 1, 2, 3, 3, 2, 1, 0)[index]
        eating = transformed_sprite(sprite, scale_x=1.0 + lean * 0.004, scale_y=1.0)
        frame = place_sprite(eating, x_shift=lean, y_shift=(index % 2))
        add_steak(frame, index)
        if index in (1, 2, 5, 6):
            add_heart(frame, 2)
    elif state == "sleep":
        sleep_bob = (3, 2, 3, 2)[index]
        frame = place_sprite(sprite, y_shift=sleep_bob)
        add_sleep_marks(frame, index)
    else:
        raise ValueError(f"Unknown state: {state}")

    return harden_alpha(frame)


def save_contact_sheet(output_dir: Path) -> None:
    sheet = Image.new(
        "RGBA",
        (CANVAS_SIZE[0] * 8, CANVAS_SIZE[1] * len(FRAME_COUNTS)),
        (242, 242, 242, 255),
    )
    draw = ImageDraw.Draw(sheet)

    for row, (state, count) in enumerate(FRAME_COUNTS.items()):
        for column in range(count):
            frame = Image.open(output_dir / state / f"{state}_{column:02}.png").convert("RGBA")
            sheet.alpha_composite(frame, (column * CANVAS_SIZE[0], row * CANVAS_SIZE[1]))
        draw.text((5, row * CANVAS_SIZE[1] + 5), state, fill=(20, 20, 20, 255))

    sheet.save(output_dir / "contact_sheet.png", optimize=True)


def run_frames_from_sheet(sheet_path: Path) -> list[Image.Image]:
    sheet = harden_alpha(Image.open(sheet_path))
    cells: list[Image.Image] = []

    for row in range(2):
        for column in range(4):
            left = round(column * sheet.width / 4)
            right = round((column + 1) * sheet.width / 4)
            top = round(row * sheet.height / 2)
            bottom = round((row + 1) * sheet.height / 2)
            cells.append(remove_tiny_components(sheet.crop((left, top, right, bottom))))

    bounds = []
    for cell in cells:
        cell_bounds = cell.getchannel("A").getbbox()
        if cell_bounds is None:
            raise ValueError("A run-sheet cell contains no visible pixels")
        bounds.append(cell_bounds)

    maximum_width = max(bound[2] - bound[0] for bound in bounds)
    maximum_height = max(bound[3] - bound[1] for bound in bounds)
    scale = min(RUN_BOX[0] / maximum_width, RUN_BOX[1] / maximum_height)
    bob = (5, 1, -3, 1, 5, 1, -3, 1)
    x_shift = (-2, 0, 2, 1, -2, 0, 2, 1)

    frames = []
    for index, (cell, bound) in enumerate(zip(cells, bounds)):
        cropped = cell.crop(bound)
        output_size = (
            max(1, round(cropped.width * scale)),
            max(1, round(cropped.height * scale)),
        )
        cycle_sprite = harden_alpha(
            cropped.resize(output_size, Image.Resampling.NEAREST)
        )
        frames.append(
            place_sprite(cycle_sprite, x_shift=x_shift[index], y_shift=bob[index])
        )
    return frames


def replace_run_frames(output_dir: Path, sheet_path: Path) -> None:
    run_dir = output_dir / "run"
    left_dir = output_dir / "run_left"
    for index, frame in enumerate(run_frames_from_sheet(sheet_path)):
        frame.save(run_dir / f"run_{index:02}.png", optimize=True)
        mirrored = frame.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
        mirrored.save(left_dir / f"run_left_{index:02}.png", optimize=True)


def assemble(
    source_path: Path,
    output_dir: Path,
    horse_id: str,
    run_sheet_path: Path | None,
    states: list[str],
) -> None:
    sprite = normalized_sprite(Image.open(source_path))
    output_dir.mkdir(parents=True, exist_ok=True)
    sprite.save(output_dir / f"{horse_id}_base.png", optimize=True)

    for state in states:
        count = FRAME_COUNTS[state]
        state_dir = output_dir / state
        left_dir = output_dir / f"{state}_left"
        state_dir.mkdir(parents=True, exist_ok=True)
        left_dir.mkdir(parents=True, exist_ok=True)

        for index in range(count):
            frame = make_frame(sprite, state, index)
            frame.save(state_dir / f"{state}_{index:02}.png", optimize=True)
            mirrored = frame.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
            mirrored.save(left_dir / f"{state}_left_{index:02}.png", optimize=True)

    if run_sheet_path is not None and "run" in states:
        replace_run_frames(output_dir, run_sheet_path)
    save_contact_sheet(output_dir)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--id", required=True)
    parser.add_argument("--run-sheet", type=Path)
    parser.add_argument(
        "--states",
        nargs="+",
        choices=tuple(FRAME_COUNTS),
        default=list(FRAME_COUNTS),
        help="Only regenerate the selected animation states (default: all).",
    )
    args = parser.parse_args()
    assemble(args.source, args.output, args.id, args.run_sheet, args.states)


if __name__ == "__main__":
    main()
