# Synthetic ICC reference images

Profiles: saucecontrol/Compact-ICC-Profiles, commit
`bdd84663061bc4ae95ca70decff54f581e27f702`, `profiles/`.
https://github.com/saucecontrol/Compact-ICC-Profiles/tree/bdd84663061bc4ae95ca70decff54f581e27f702

The upstream author releases these profiles under CC0:
https://github.com/saucecontrol/Compact-ICC-Profiles/blob/bdd84663061bc4ae95ca70decff54f581e27f702/readme.md

Images contain only our generated flat patches, no user or third-party photos.
`generate.py` uses the checked-in profiles and records independently calculated
Little CMS reference RGB values in `reference.json`. Linear RGB mid-grey must
become approximately 188, rather than retain encoded value 128. P3 patches also
change channel values. This detects profile stripping or mere relabelling.

JPEG comparisons sample block centers, away from compression boundaries.
References include source JPEG decoding; exported JPEG has a separate loss
tolerance. Display P3 output is converted/clipped to the editor's SDR sRGB gamut;
this feature does not claim a wide-gamut/HDR editing surface.

`test1.icc` (CMYK LUT), `test3.icc` (RGB LUT v2), `test4.icc` (RGB LUT v4)
are explicitly non-production test profiles from Little-CMS `testbed/`, commit
`7717fce0d85447ef3b2df0cca2e99207c15eeecd`. The upstream MIT license is
included as `LCMS-LICENSE.txt`. Generated images test conversion/fragmentation;
these profiles are not distributed as production output profiles.
https://github.com/mm2/Little-CMS/tree/7717fce0d85447ef3b2df0cca2e99207c15eeecd/testbed

References use perceptual intent, matching the pinned skcms A2B0-before-A2B1
API contract. Matrix/TRC tolerance is RGB ±3 (±5 after JPEG). LUT tolerance is
CIE76 ≤3.0 (≤3.5 after JPEG), measured from all three output channels with the
same RGB-to-Lab conversion. LCMS/skcms interpolation differs: CMYK cyan R was
109/105, v4 dark RGB was 22/22/22 versus approximately28/27/27. This distinction
is explicit; LUT output is not described as pixel-identical to LCMS. Reopening
canonical exports allows one 8-bit code step for native decoding/ICC rounding.
The original linear, gray and P3 channel checks were retained.
