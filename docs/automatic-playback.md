# Automatic MP4 fallback

This optional negotiation uses existing playback and HTTP grants. A source
supporting both DASH and MP4 can declare `playback.automaticMp4Fallback: true`
and include both containers. The host sends `automaticMp4MaxHeight` on an
automatic resolveMedia selection only for non-preview, unencrypted content
with a known duration, audio and dimensions. The bound is the short side
of the selected video. Both sides must opt in on that request.

If a selected DASH track has no permitted locator, the plugin may return
one ordinary HTTP video/mp4 resource with audio, echoing the same `workId`,
`assetId`, `durationMs` and `fallbackFor` (the supplied variantId), and a
positive `fallbackHeight` no greater than the bound. Return the normal
error on authentication, access, restriction or protocol failures.
All HTTP checks and revocation rules still apply. Fallbacks are session
only and cannot stand in for selected tracks during saving or inspection.

Older hosts omit the request field. Older sources omit the declaration.
Either omission keeps the exact DASH contract, as do manual format changes.
