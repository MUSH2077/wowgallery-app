# Photo View local patch

This is the MIT-licensed runtime of [Photo View 0.15.0](https://pub.dev/packages/photo_view/versions/0.15.0), copied without examples, assets or development tooling. The upstream copyright and license are retained in `LICENSE`.

- Archive: `https://pub.dev/api/archives/photo_view-0.15.0.tar.gz`
- Archive SHA-256: `1fc3d970a91295fbd1364296575f854c9863f225505c28c46e0a03e48960c75e` (the previously locked hosted dependency).
- Checked 2026-10-15: pub.dev still lists 0.15.0 as latest; upstream main `a13ca2fc387a3fb1276126959e092c44d0029987` still has the same size-listener ownership issue.

In `lib/src/photo_view_wrappers.dart`, the size-only image-stream listener disposes each received `ImageInfo` in `finally`, and its unused field/self-assignment is removed. Flutter gives each listener its own handle; the rendering `Image` retains its separate handle. This preserves full-size decode, layout and gestures. See [Flutter's listener ownership contract](https://api.flutter.dev/flutter/painting/ImageStreamListener/onImage.html).

`PhotoViewGalleryPageOptions.loadingBuilder` is an optional per-page override of the gallery loading builder. The host binds held transition pixels to their own asset index; a gallery-wide builder could show the initial image in a different, still-decoding page during a partial swipe. When omitted, the original gallery-level builder and behavior are retained. The host continuity regression exercises a partially dragged, decoding neighbor and verifies that it cannot borrow the initial page pixels.

The host regression `closing viewer releases every decoded image handle` exercises the public `SourceMediaViewer`, then unmounts and evicts the ordinary cache without forcing GC. It failed with the hosted package and passes with this patch. Device allocation/recovery evidence is recorded in `docs/graphics_resource_lifecycle.md`.

In `lib/src/core/photo_view_hit_corners.dart`, a scaled image matching the viewport within Flutter's floating-point tolerance yields its single-finger drag to the parent pager. This handles fractional logical display sizes on both axes. The viewer's fractional viewport regression checks successive forward and backward swipes.

When upgrading, compare upstream with these runtime patches, rerun the host viewer/animation tests and device graphics recovery checks, and remove the local copy once upstream supplies equivalent behavior. Do not edit the shared Pub cache or carry these patches into unrelated package changes.
