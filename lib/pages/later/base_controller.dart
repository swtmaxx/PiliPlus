import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/user.dart';
import 'package:PiliPlus/models/common/later_view_type.dart';
import 'package:PiliPlus/models_new/later/list.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:get/get.dart';

class LaterUpItem {
  const LaterUpItem({
    required this.mid,
    required this.name,
    this.face,
    required this.count,
  });

  final int mid;
  final String name;
  final String? face;
  final int count;
}

class _UpAccumulator {
  _UpAccumulator({
    required this.mid,
    required this.name,
    this.face,
  });

  final int mid;
  final String name;
  final String? face;
  int count = 0;
}

class LaterBaseController extends GetxController {
  static const int pgcFilterMid = -2;

  RxBool enableMultiSelect = false.obs;
  RxInt checkedCount = 0.obs;

  RxList<int> counts = List.filled(LaterViewType.values.length, -1).obs;

  late double dx = 0;
  late final RxBool isPlayAll = Pref.enablePlayAll.obs;

  /// Currently selected UP mid for filtering (`null` means all).
  final RxnInt selectedUpMid = RxnInt();

  final Map<bool, List<LaterItemModel>> _fullCache = {};
  final Map<bool, bool> _fullLoaded = {};
  final Map<bool, int> _cacheGen = {};
  final Map<bool, Future<LoadingState<List<LaterItemModel>>>> _inFlightFull =
      {};

  void setIsPlayAll(bool isPlayAll) {
    if (this.isPlayAll.value == isPlayAll) return;
    this.isPlayAll.value = isPlayAll;
    GStorage.setting.put(SettingBoxKey.enablePlayAll, isPlayAll);
  }

  void selectUpMid(int? mid) {
    if (mid == null || selectedUpMid.value == mid) {
      selectedUpMid.value = null;
    } else {
      selectedUpMid.value = mid;
    }
  }

  static int resolveUpMid(LaterItemModel item) {
    return item.owner?.mid ?? pgcFilterMid;
  }

  static String resolveUpName(LaterItemModel item) {
    final name = item.owner?.name;
    if (name != null && name.isNotEmpty) {
      return name;
    }
    return item.isPgc == true ? '番剧/其他' : '其他';
  }

  static bool matchesProgressFilter(
    LaterItemModel item,
    LaterViewType viewType,
  ) {
    return switch (viewType) {
      LaterViewType.toView => item.progress == null || item.progress == 0,
      LaterViewType.viewed => item.progress == -1,
      LaterViewType.all || LaterViewType.unfinished => true,
    };
  }

  static List<LaterUpItem> extractUpList(List<LaterItemModel> items) {
    if (items.isEmpty) return const <LaterUpItem>[];
    final map = <int, _UpAccumulator>{};
    for (final item in items) {
      final mid = resolveUpMid(item);
      final acc = map.putIfAbsent(
        mid,
        () => _UpAccumulator(
          mid: mid,
          name: resolveUpName(item),
          face: item.owner?.face,
        ),
      );
      acc.count++;
    }
    return map.values
        .map(
          (e) => LaterUpItem(
            mid: e.mid,
            name: e.name,
            face: e.face,
            count: e.count,
          ),
        )
        .toList()
      ..sort((a, b) => b.count.compareTo(a.count));
  }

  static Future<LoadingState<(List<LaterItemModel>, int)>> fetchAllPages({
    required int viewed,
    required bool asc,
    int ps = 100,
    bool Function()? isCanceled,
  }) async {
    final items = <LaterItemModel>[];
    final seenAids = <int>{};
    int totalCount = 0;
    int rawFetched = 0;
    int page = 1;

    while (page <= 200) {
      if (isCanceled?.call() == true) {
        return const Error('已取消加载');
      }
      final res = await UserHttp.seeYouLater(
        page: page,
        viewed: viewed,
        asc: asc,
        ps: ps,
      );
      switch (res) {
        case Success(:final response):
          totalCount = response.count ?? totalCount;
          final list = response.list;
          if (list == null || list.isEmpty) {
            return Success((items, totalCount));
          }
          rawFetched += list.length;
          for (final item in list) {
            final aid = item.aid;
            if (aid == null || seenAids.add(aid)) {
              items.add(item);
            }
          }
          if (rawFetched >= totalCount) {
            return Success((items, totalCount));
          }
          page++;
        case Error(:final errMsg):
          return Error(errMsg);
        case Loading():
          return const Error(null);
      }
    }
    return Success((items, totalCount));
  }

  void syncLocalTabCounts(List<LaterItemModel> allItems) {
    int toViewCount = 0;
    int viewedCount = 0;
    for (final item in allItems) {
      if (item.progress == null || item.progress == 0) {
        toViewCount++;
      } else if (item.progress == -1) {
        viewedCount++;
      }
    }
    counts[LaterViewType.toView.index] = toViewCount;
    counts[LaterViewType.viewed.index] = viewedCount;
  }

  void updateFullCacheFromAll({
    required bool asc,
    required List<LaterItemModel> items,
    required int totalCount,
  }) {
    _cacheGen[asc] = (_cacheGen[asc] ?? 0) + 1;
    final copied = List<LaterItemModel>.of(items);
    _fullCache[asc] = copied;
    _fullLoaded[asc] = true;
    counts[LaterViewType.all.index] = totalCount;
    syncLocalTabCounts(copied);
  }

  Future<LoadingState<List<LaterItemModel>>> ensureFullList({
    required bool asc,
    bool forceRefresh = false,
  }) {
    if (forceRefresh) {
      invalidateCache(asc: asc);
    } else if (_fullLoaded[asc] == true && _fullCache[asc] != null) {
      return Future.value(Success(_fullCache[asc]!));
    }

    final existing = _inFlightFull[asc];
    if (existing != null) {
      return existing;
    }

    final gen = _cacheGen[asc] ?? 0;
    late final Future<LoadingState<List<LaterItemModel>>> future;
    future = _doFetchFullList(asc: asc, gen: gen).whenComplete(() {
      if (identical(_inFlightFull[asc], future)) {
        _inFlightFull.remove(asc);
      }
    });
    _inFlightFull[asc] = future;
    return future;
  }

  Future<LoadingState<List<LaterItemModel>>> _doFetchFullList({
    required bool asc,
    required int gen,
  }) async {
    final res = await fetchAllPages(
      viewed: LaterViewType.all.type,
      asc: asc,
      isCanceled: () => (_cacheGen[asc] ?? 0) != gen,
    );
    switch (res) {
      case Success(:final response):
        final (items, totalCount) = response;
        if ((_cacheGen[asc] ?? 0) == gen) {
          _fullCache[asc] = items;
          _fullLoaded[asc] = true;
          counts[LaterViewType.all.index] = totalCount;
          syncLocalTabCounts(items);
        }
        return Success(items);
      case Error(:final errMsg):
        return Error(errMsg);
      case Loading():
        return const Error(null);
    }
  }

  void removeItemsByAid(Set<int> aids) {
    if (aids.isEmpty) return;
    List<LaterItemModel>? syncedItems;
    for (final entry in _fullCache.entries) {
      entry.value.removeWhere((e) => e.aid != null && aids.contains(e.aid));
      if (_fullLoaded[entry.key] == true) {
        syncedItems ??= entry.value;
      }
    }
    if (syncedItems != null) {
      syncLocalTabCounts(syncedItems);
    }
  }

  void invalidateCache({bool? asc}) {
    if (asc != null) {
      _cacheGen[asc] = (_cacheGen[asc] ?? 0) + 1;
      _fullLoaded[asc] = false;
      _fullCache.remove(asc);
      _inFlightFull.remove(asc);
    } else {
      for (final key in [false, true]) {
        _cacheGen[key] = (_cacheGen[key] ?? 0) + 1;
        _fullLoaded[key] = false;
      }
      _fullCache.clear();
      _inFlightFull.clear();
    }
  }
}
