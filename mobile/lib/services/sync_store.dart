import '../models/sync_outbox.dart';

/// Storage operations used by sync; implementations save each page atomically.
abstract class SyncStore {
  Future<int> getLastSyncedVersion();
  Future<String?> getLastSyncedTimestamp();
  Future<void> applyDelta({
    required List<dynamic> updatedProducts,
    required List<dynamic> deletedProductIds,
    required List<dynamic> updatedCategories,
    required List<dynamic> deletedCategoryIds,
    required int latestVersion,
    required String? syncTimestamp,
  });
  Future<List<SyncOutbox>> getAllOutbox();
  Future<void> clearOutboxItems(List<int> isarIds);
  Future<void> incrementOutboxRetry(int id);
}
