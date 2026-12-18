# WowGallery launcher icon

User-selected concept D: a white-haired, blue-eyed chibi mascot with a surprised
expression and a photo hairclip. Generated with the built-in image generation
tool using the sister project's `wowpaper-engine/assets/icon/wow_icon.png` as
the user-supplied style reference. The photo hairclip distinguishes Gallery from
the gear motif in Wowpaper Engine.

The source is `wowgallery.png`. Regenerate Android resources from `client/`:

```sh
dart run flutter_launcher_icons
```

Configuration lives in `client/flutter_launcher_icons.yaml`. The adaptive icon
uses a 16 percent foreground inset, matching the sister application's layout.
This illustrated icon does not supply a monochrome themed-icon layer.
