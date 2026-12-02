"""Compare deterministic benchmark captures (requires Pillow).

python tests/compare_renderer_captures.py <baseline-prefix> <optimized-prefix>
"""

import sys
from PIL import Image, ImageChops


def main():
    failed = False
    for tick in (179, 239, 359):
        a = Image.open(f"{sys.argv[1]}-{tick}.png").convert("RGB")
        b = Image.open(f"{sys.argv[2]}-{tick}.png").convert("RGB")
        if a.size != b.size:
            raise AssertionError(f"{tick}: capture sizes differ")
        diff = ImageChops.difference(a, b)
        maximum = max(high for _, high in diff.getextrema())
        pixels = diff.tobytes()
        changed = sum(any(pixels[i:i + 3]) for i in range(0, len(pixels), 3))
        print(f"tick={tick} max_channel_delta={maximum} changed_pixels={changed}")
        failed |= maximum > 1
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
