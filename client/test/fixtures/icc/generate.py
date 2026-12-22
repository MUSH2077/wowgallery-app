"""Regenerate synthetic color patches with Pillow 11.1 / Little CMS 2.16.

Profiles are CC0 from Compact-ICC-Profiles at the revision in PROVENANCE.md.
No network access is used by this generator. Reference pixels are computed by
Little CMS, independently of Flutter/Skia, using perceptual intent (Skia's
documented A2B0-before-A2B1 default).
"""

import hashlib
import io
import json
from pathlib import Path

from PIL import Image, ImageCms, features

ROOT = Path(__file__).resolve().parent
PATCHES = [(128, 128, 128), (160, 100, 80), (80, 140, 100),
           (100, 80, 160), (20, 20, 20), (240, 240, 240)]


def main():
    destination = ImageCms.ImageCmsProfile(str(ROOT / 'sRGB-v4.icc'))
    cases = []
    for name, mode in [('scRGB-v2', 'RGB'), ('DisplayP3-v4', 'RGB'),
                       ('sGrey-v4', 'L'), ('test1', 'CMYK'),
                       ('test3', 'RGB'), ('test4', 'RGB')]:
        profile_bytes = (ROOT / f'{name}.icc').read_bytes()
        profile = ImageCms.ImageCmsProfile(io.BytesIO(profile_bytes))
        original = Image.new(mode, (192, 32))
        colors = ([(0, 0, 0, 0), (128, 0, 0, 0), (0, 128, 0, 0),
                   (0, 0, 128, 0), (0, 0, 0, 128), (64, 32, 16, 8)]
                  if mode == 'CMYK' else PATCHES)
        for index, rgb in enumerate(colors):
            original.paste(rgb if mode in ('RGB', 'CMYK') else rgb[0],
                           (index * 32, 0, (index + 1) * 32, 32))
        for extension in (['jpg'] if mode == 'CMYK' else ['png', 'jpg']):
            path = ROOT / f'{name}.{extension}'
            original.save(path, icc_profile=profile_bytes, quality=100,
                          subsampling=0)
            # Reference starts with decoded source samples, including JPEG loss.
            decoded = Image.open(path)
            converted = ImageCms.profileToProfile(
                decoded, profile, destination, outputMode='RGB',
                renderingIntent=ImageCms.Intent.PERCEPTUAL)
            cases.append({'file': path.name,
                          'sha256': hashlib.sha256(path.read_bytes()).hexdigest(),
                          'rgb': [list(converted.getpixel((i * 32 + 16, 16)))
                                  for i in range(len(PATCHES))]})
    oriented = Image.open(ROOT / 'DisplayP3-v4.jpg')
    exif = Image.Exif()
    exif[274] = 6
    exif[270] = 'synthetic-private-description'
    oriented.save(ROOT / 'oriented-p3.jpg', quality=100, subsampling=0,
                  exif=exif, icc_profile=(ROOT / 'DisplayP3-v4.icc').read_bytes())
    (ROOT / 'reference.json').write_text(json.dumps({
        'pillow': Image.__version__, 'lcms': features.version('littlecms2'),
        'intent': 'perceptual', 'cases': cases}, indent=2) + '\n')


if __name__ == '__main__':
    main()
