import '../../core/preferences.dart';
import '../../plugins/gallery_state.dart';
import '../../shared/widgets/gallery_density.dart';

/// Builds a [GridPinchConfig] bound to [GalleryState] without introducing a
/// `shared/` -> `plugins/` dependency.
GridPinchConfig gridPinchConfig(
  GalleryState gallery,
  String scope,
  Map<String, dynamic> settings, {
  bool host = false,
}) => GridPinchConfig(
  owner: gallery,
  scope: scope,
  settings: settings,
  host: host,
  onSave: (changes) async {
    if (!loadLocalAppPreferences(
      gallery.store.preferences,
    ).rememberBrowsePinch) {
      return;
    }
    if (host) {
      await gallery.changeHostDisplay(scope, changes);
    } else {
      await gallery.changeDisplay(scope, changes);
    }
  },
);
