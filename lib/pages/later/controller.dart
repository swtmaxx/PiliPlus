import 'package:PiliPlus/common/widgets/dialog/dialog.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/user.dart';
import 'package:PiliPlus/models/common/later_view_type.dart';
import 'package:PiliPlus/models/common/video/source_type.dart';
import 'package:PiliPlus/models/model_owner.dart';
import 'package:PiliPlus/models_new/fav/fav_detail/cnt_info.dart';
import 'package:PiliPlus/models_new/later/data.dart';
import 'package:PiliPlus/models_new/later/list.dart';
import 'package:PiliPlus/models_new/media_list/media_list.dart';
import 'package:PiliPlus/models_new/media_list/page.dart' as media_list;
import 'package:PiliPlus/pages/common/common_list_controller.dart'
    show CommonListController;
import 'package:PiliPlus/pages/common/multi_select/base.dart';
import 'package:PiliPlus/pages/common/multi_select/multi_select_controller.dart';
import 'package:PiliPlus/pages/later/base_controller.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/extension/scroll_controller_ext.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:collection/collection.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

mixin BaseLaterController
    on
        CommonListController<LaterData, LaterItemModel>,
        CommonMultiSelectMixin<LaterItemModel>,
        DeleteItemMixin<LaterData, LaterItemModel> {
  ValueChanged<int>? updateCount;

  void onItemsRemoved(Set<LaterItemModel> removeList) {}

  @override
  void onRemove() {
    showConfirmDialog(
      context: Get.context!,
      title: const Text('提示'),
      content: const Text('确认删除所选稍后再看吗？'),
      onConfirm: () async {
        final removeList = allChecked.toSet();
        SmartDialog.showLoading(msg: '请求中');
        final res = await UserHttp.toViewDel(
          aids: removeList.map((item) => item.aid).join(','),
        );
        if (res.isSuccess) {
          updateCount?.call(removeList.length);
          afterDelete(removeList);
        }
        SmartDialog.dismiss();
      },
    );
  }

  // single
  void toViewDel(BuildContext context, int index, int aid) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('提示'),
        content: const Text('即将移除该视频，确定是否移除'),
        actions: [
          TextButton(
            onPressed: Get.back,
            child: Text(
              '取消',
              style: TextStyle(color: Theme.of(context).colorScheme.outline),
            ),
          ),
          TextButton(
            onPressed: () async {
              Get.back();
              final res = await UserHttp.toViewDel(aids: aid);
              if (res.isSuccess) {
                final list = loadingState.value.data!;
                final removedItem = list.removeAt(index);
                loadingState.refresh();
                updateCount?.call(1);
                onItemsRemoved({removedItem});
              }
            },
            child: const Text('确认移除'),
          ),
        ],
      ),
    );
  }
}

class LaterController extends MultiSelectController<LaterData, LaterItemModel>
    with BaseLaterController {
  LaterController(this.laterViewType);
  final LaterViewType laterViewType;

  late final mid = Accounts.main.mid;

  final RxBool asc = false.obs;

  final LaterBaseController baseCtr = Get.put(LaterBaseController());

  final List<LaterItemModel> _sourceItems = [];
  final RxList<LaterUpItem> upList = <LaterUpItem>[].obs;
  final RxBool isAllLoaded = false.obs;
  final RxBool isExpandingAll = false.obs;

  int _loadGen = 0;
  bool _forceRefreshNext = false;
  bool _skipNextForceRefresh = false;
  Worker? _upFilterWorker;

  @override
  RxBool get enableMultiSelect => baseCtr.enableMultiSelect;

  @override
  RxInt get rxCount => baseCtr.checkedCount;

  @override
  ValueChanged<int>? get updateCount => null;

  bool get isFilteredMode =>
      laterViewType.isLocalFilter || baseCtr.selectedUpMid.value != null;

  String get playAllTitle {
    final upMid = baseCtr.selectedUpMid.value;
    if (upMid != null) {
      final up = upList.firstWhereOrNull((e) => e.mid == upMid);
      if (up != null) {
        return '${up.name} · ${laterViewType.title}';
      }
    }
    if (laterViewType != LaterViewType.all) {
      return '稍后再看 · ${laterViewType.title}';
    }
    return '稍后再看';
  }

  List<MediaListItemModel> buildFilteredMediaList(List<LaterItemModel> items) {
    final result = <MediaListItemModel>[];
    for (final item in items) {
      if (item.cid == null ||
          item.pgcLabel?.isNotEmpty == true ||
          item.isPgc == true ||
          item.isPugv == true) {
        continue;
      }
      result.add(
        MediaListItemModel(
          aid: item.aid,
          cover: item.pic,
          duration: item.duration,
          pages: [media_list.Page(id: item.cid)],
          title: item.title ?? '',
          type: 2,
          upper: Owner(
            mid: item.owner?.mid,
            name: item.owner?.name ?? '',
            face: item.owner?.face,
          ),
          cntInfo: CntInfo(
            play: item.stat?.view,
            danmaku: item.stat?.danmaku,
          ),
          bvid: item.bvid,
          badge: item.isCharging == true
              ? '充电专属'
              : item.isPugv == true
              ? '课堂'
              : item.pgcLabel,
        ),
      );
    }
    return result;
  }

  @override
  Future<LoadingState<LaterData>> customGetData() => UserHttp.seeYouLater(
    page: page,
    viewed: laterViewType.type,
    asc: asc.value,
  );

  @override
  void onInit() {
    _upFilterWorker = ever(baseCtr.selectedUpMid, (_) => _applyUpFilter());
    super.onInit();
    queryData();
  }

  @override
  void onClose() {
    _upFilterWorker?.dispose();
    super.onClose();
  }

  @override
  Future<void> queryData([bool isRefresh = true]) async {
    if (!laterViewType.isLocalFilter) {
      return super.queryData(isRefresh);
    }
    if (isLoading || (!isRefresh && isEnd)) return;
    isLoading = true;
    final gen = _loadGen;
    final forceRefresh = _forceRefreshNext;
    _forceRefreshNext = false;

    final res = await baseCtr.ensureFullList(
      asc: asc.value,
      forceRefresh: forceRefresh,
    );
    if (gen != _loadGen) {
      isLoading = false;
      return;
    }

    switch (res) {
      case Success(:final response):
        _sourceItems
          ..clear()
          ..addAll(
            response.where(
              (item) => LaterBaseController.matchesProgressFilter(
                item,
                laterViewType,
              ),
            ),
          );
        isEnd = true;
        isAllLoaded.value = true;
        baseCtr.counts[laterViewType.index] = _sourceItems.length;
        _refreshUpListAndApplyFilter();
      case Error(:final errMsg):
        if (isRefresh) {
          loadingState.value = Error(errMsg);
        }
      case Loading():
        break;
    }
    isLoading = false;
  }

  @override
  bool customHandleResponse(bool isRefresh, Success<LaterData> response) {
    if (laterViewType.isLocalFilter) return false;
    final data = response.response;
    final totalCount = data.count ?? 0;
    baseCtr.counts[laterViewType.index] = totalCount;

    final dataList = data.list ?? <LaterItemModel>[];
    if (isRefresh) {
      _sourceItems
        ..clear()
        ..addAll(dataList);
      isEnd = dataList.isEmpty || _sourceItems.length >= totalCount;
    } else if (dataList.isEmpty) {
      isEnd = true;
    } else {
      final seenAids = _sourceItems.map((e) => e.aid).whereType<int>().toSet();
      for (final item in dataList) {
        final aid = item.aid;
        if (aid == null || seenAids.add(aid)) {
          _sourceItems.add(item);
        }
      }
      if (_sourceItems.length >= totalCount) {
        isEnd = true;
      }
    }

    isAllLoaded.value = isEnd;
    if (laterViewType == LaterViewType.all && isEnd) {
      baseCtr.updateFullCacheFromAll(
        asc: asc.value,
        items: _sourceItems,
        totalCount: totalCount,
      );
    }

    _refreshUpListAndApplyFilter();
    return true;
  }

  void _refreshUpListAndApplyFilter() {
    upList.value = LaterBaseController.extractUpList(_sourceItems);
    final selectedMid = baseCtr.selectedUpMid.value;
    if (selectedMid != null && !upList.any((u) => u.mid == selectedMid)) {
      // Triggers _applyUpFilter via _upFilterWorker.
      baseCtr.selectedUpMid.value = null;
      return;
    }
    _applyUpFilter();
  }

  void _applyUpFilter() {
    if (_sourceItems.isEmpty && loadingState.value is! Success) {
      return;
    }
    final selectedMid = baseCtr.selectedUpMid.value;
    final filtered = selectedMid == null
        ? List<LaterItemModel>.of(_sourceItems)
        : _sourceItems
              .where((e) => LaterBaseController.resolveUpMid(e) == selectedMid)
              .toList();
    loadingState.value = Success(filtered);
  }

  void syncUpFilterOnTabActive() {
    if (!loadingState.value.isSuccess) return;
    final selectedMid = baseCtr.selectedUpMid.value;
    if (selectedMid != null && !upList.any((u) => u.mid == selectedMid)) {
      baseCtr.selectedUpMid.value = null;
    }
  }

  void selectUpMid(int? mid) {
    if (enableMultiSelect.value) {
      handleSelect();
    }
    baseCtr.selectUpMid(mid);
  }

  Future<void> loadAllRemaining() async {
    if (isExpandingAll.value || isAllLoaded.value || laterViewType.isLocalFilter) {
      return;
    }
    isExpandingAll.value = true;
    final gen = _loadGen;
    final currentAsc = asc.value;

    final LoadingState<List<LaterItemModel>> res;
    if (laterViewType == LaterViewType.all) {
      res = await baseCtr.ensureFullList(asc: currentAsc);
    } else {
      final fetched = await LaterBaseController.fetchAllPages(
        viewed: laterViewType.type,
        asc: currentAsc,
        isCanceled: () => gen != _loadGen,
      );
      res = switch (fetched) {
        Success(:final response) => () {
          final (items, totalCount) = response;
          baseCtr.counts[laterViewType.index] = totalCount;
          return Success(items);
        }(),
        Error(:final errMsg) => Error(errMsg),
        Loading() => const Error(null),
      };
    }

    if (gen != _loadGen) {
      isExpandingAll.value = false;
      return;
    }

    switch (res) {
      case Success(:final response):
        _sourceItems
          ..clear()
          ..addAll(response);
        isEnd = true;
        isAllLoaded.value = true;
        _refreshUpListAndApplyFilter();
      case Error(:final errMsg):
        if (errMsg != null && errMsg != '已取消加载') {
          SmartDialog.showToast(errMsg);
        }
      case Loading():
        break;
    }
    isExpandingAll.value = false;
  }

  void _removeAidsLocally(Set<int> aids) {
    if (aids.isEmpty) return;
    final beforeLen = _sourceItems.length;
    _sourceItems.removeWhere((e) => e.aid != null && aids.contains(e.aid));
    final removedCount = beforeLen - _sourceItems.length;
    if (removedCount <= 0) return;

    final idx = laterViewType.index;
    if (laterViewType.isLocalFilter) {
      baseCtr.counts[idx] = _sourceItems.length;
    } else if (baseCtr.counts[idx] > 0) {
      baseCtr.counts[idx] = (baseCtr.counts[idx] - removedCount).clamp(
        0,
        baseCtr.counts[idx],
      );
    }
    _refreshUpListAndApplyFilter();
  }

  @override
  void onItemsRemoved(Set<LaterItemModel> removeList) {
    final aids = removeList.map((e) => e.aid).whereType<int>().toSet();
    if (aids.isEmpty) return;

    baseCtr.removeItemsByAid(aids);
    _removeAidsLocally(aids);

    for (final item in LaterViewType.values) {
      if (item == laterViewType) continue;
      try {
        Get.find<LaterController>(
          tag: item.type.toString(),
        )._removeAidsLocally(aids);
      } catch (_) {}
    }
  }

  @override
  Future<void> afterDelete(Set<LaterItemModel> removeList) async {
    final list = loadingState.value.data;
    if (list != null) {
      if (removeList.length == list.length) {
        list.clear();
      } else if (removeList.length == 1) {
        list.remove(removeList.first);
      } else {
        list.removeWhere(removeList.contains);
      }
    }
    if (enableMultiSelect.value) {
      rxCount.value = 0;
      enableMultiSelect.value = false;
    }
    onItemsRemoved(removeList);
    if (_sourceItems.isEmpty && !isEnd) {
      onReload();
    }
  }

  // 一键清空
  void toViewClear(BuildContext context, [int? cleanType]) {
    String content = switch (cleanType) {
      1 => '确定清空已失效视频吗？',
      2 => '确定清空已看完视频吗？',
      _ => '确定清空稍后再看列表吗？',
    };
    showConfirmDialog(
      context: context,
      title: const Text('确认'),
      content: Text(content),
      onConfirm: () async {
        final res = await UserHttp.toViewClear(cleanType);
        if (res.isSuccess) {
          baseCtr.invalidateCache();
          baseCtr.selectedUpMid.value = null;
          onReload();
          final restTypes = List<LaterViewType>.from(LaterViewType.values)
            ..remove(laterViewType);
          for (final item in restTypes) {
            try {
              Get.find<LaterController>(tag: item.type.toString()).onReload();
            } catch (_) {}
          }
          SmartDialog.showToast('已清空');
        } else {
          res.toast();
        }
      },
    );
  }

  // 稍后再看播放全部
  void toViewPlayAll() {
    if (loadingState.value case Success(:final response)) {
      if (response == null || response.isEmpty) return;
      final filteredMode = isFilteredMode;
      final mediaList = filteredMode ? buildFilteredMediaList(response) : null;
      if (filteredMode && (mediaList == null || mediaList.isEmpty)) {
        SmartDialog.showToast('当前列表暂无可连播的投稿视频');
        return;
      }

      for (LaterItemModel item in response) {
        if (item.cid == null ||
            item.pgcLabel?.isNotEmpty == true ||
            (filteredMode && (item.isPgc == true || item.isPugv == true))) {
          continue;
        } else {
          PageUtils.toVideoPage(
            bvid: item.bvid,
            cid: item.cid!,
            cover: item.pic,
            title: item.title,
            dimension: item.dimension,
            extraArguments: filteredMode
                ? {
                    'sourceType': SourceType.watchLater,
                    'count': mediaList!.length,
                    'favTitle': playAllTitle,
                    'mediaId': mid,
                    'desc': asc.value,
                    'mediaList': mediaList,
                  }
                : {
                    'sourceType': SourceType.watchLater,
                    'count': baseCtr.counts[LaterViewType.all.index],
                    'favTitle': '稍后再看',
                    'mediaId': mid,
                    'desc': asc.value,
                  },
          );
          break;
        }
      }
    }
  }

  @override
  Future<void> onRefresh() {
    _loadGen++;
    isExpandingAll.value = false;
    final isFromReload = _skipNextForceRefresh;
    _skipNextForceRefresh = false;
    if (laterViewType.isLocalFilter) {
      if (!isFromReload) {
        _forceRefreshNext = true;
      }
    } else {
      isAllLoaded.value = false;
      if (laterViewType == LaterViewType.all && !isFromReload) {
        baseCtr.invalidateCache(asc: asc.value);
      }
    }
    return super.onRefresh();
  }

  @override
  Future<void> onReload() {
    _loadGen++;
    _skipNextForceRefresh = true;
    isExpandingAll.value = false;
    if (!laterViewType.isLocalFilter) {
      isAllLoaded.value = false;
    }
    _sourceItems.clear();
    upList.clear();
    scrollController.jumpToTop();
    return super.onReload();
  }
}
