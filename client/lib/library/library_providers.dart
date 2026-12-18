import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../plugins/source_registry.dart';
import '../plugins/local_favorites.dart';
import '../plugins/creator_library.dart';

final localFavoritesProvider = FutureProvider<LocalFavoriteStore>(
  (ref) async =>
      (await ref.watch(sourceRegistryProvider.future)).localFavorites,
);
final creatorLibraryProvider = FutureProvider<CreatorLibraryStore>(
  (ref) async =>
      (await ref.watch(sourceRegistryProvider.future)).creatorLibrary,
);
