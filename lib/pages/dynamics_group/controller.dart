import 'package:PiliPlus/http/dynamics.dart';
import 'package:PiliPlus/http/follow.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/member.dart';
import 'package:PiliPlus/http/msg.dart';
import 'package:PiliPlus/models/common/dynamic/dynamics_type.dart';
import 'package:PiliPlus/models/dynamics/result.dart';
import 'package:PiliPlus/models_new/follow/list.dart';
import 'package:PiliPlus/pages/common/common_controller.dart';
import 'package:PiliPlus/pages/common/common_list_controller.dart';
import 'package:PiliPlus/pages/dynamics/controller.dart';
import 'package:PiliPlus/pages/dynamics/widgets/date_jump.dart';
import 'package:PiliPlus/pages/dynamics_group/model.dart';
import 'package:PiliPlus/services/account_service.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/extension/scroll_controller_ext.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:collection/collection.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

class DynamicsGroupController
    extends CommonListController<DynamicsDataModel, DynamicItemModel>
    with AccountMixin, RefreshImplMixin, DynamicsDateJumpMixin {
  static const int _maxScanPages = 10;
  static const int _targetMinItems = 5;
  static const int _maxMemberPages = 20;
  static const int _memberPageSize = 50;

  final dynamicsController = Get.find<DynamicsController>();

  final RxList<DynamicGroupItem> groups = <DynamicGroupItem>[].obs;
  final RxnString selectedGroupKey = RxnString();
  final RxBool isLoadingGroups = false.obs;
  final RxBool hasMoreRaw = false.obs;

  final Map<int, Set<int>> _biliTagMidsCache = {};
  List<FollowItemModel>? _cachedFollowings;

  String? _rawOffset;
  int _loadGen = 0;
  bool _skipNextTagCacheClear = false;

  DynamicGroupItem? get currentGroup {
    final key = selectedGroupKey.value;
    if (key == null) return null;
    return groups.firstWhereOrNull((e) => e.key == key);
  }

  @override
  void onInit() {
    super.onInit();
    loadGroups();
  }

  List<DynamicGroupItem> _readLocalGroups() {
    final raw = GStorage.setting.get(SettingBoxKey.localDynamicGroups) as String?;
    return DynamicGroupItem.decodeLocalList(raw);
  }

  Future<void> _saveLocalGroups(List<DynamicGroupItem> localGroups) {
    return GStorage.setting.put(
      SettingBoxKey.localDynamicGroups,
      DynamicGroupItem.encodeLocalList(localGroups),
    );
  }

  Future<void> loadGroups({bool refreshDynamics = true}) async {
    isLoadingGroups.value = true;
    final localGroups = _readLocalGroups();
    final biliGroups = <DynamicGroupItem>[];

    if (Accounts.main.isLogin) {
      final res = await MemberHttp.followUpTags();
      if (res case Success(:final response)) {
        for (final tag in response) {
          if (tag.tagid == null) continue;
          biliGroups.add(
            DynamicGroupItem.bili(
              tagid: tag.tagid!,
              name: tag.name ?? '分组',
              count: tag.count,
            ),
          );
        }
      }
    }

    groups
      ..clear()
      ..addAll(biliGroups)
      ..addAll(localGroups);

    isLoadingGroups.value = false;

    if (groups.isEmpty) {
      selectedGroupKey.value = null;
      hasMoreRaw.value = false;
      loadingState.value = const Success(<DynamicItemModel>[]);
      return;
    }

    final currentKey = selectedGroupKey.value;
    if (currentKey == null || !groups.any((e) => e.key == currentKey)) {
      selectedGroupKey.value = groups.first.key;
    }

    if (refreshDynamics) {
      await onReload();
    }
  }

  void selectGroup(String key) {
    if (selectedGroupKey.value == key) {
      onReload();
      return;
    }
    selectedGroupKey.value = key;
    _skipNextTagCacheClear = true;
    onReload();
  }

  Future<void> createLocalGroup(String name, List<int> mids) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final newGroup = DynamicGroupItem.local(id: id, name: trimmed, mids: mids);
    final locals = _readLocalGroups()..add(newGroup);
    await _saveLocalGroups(locals);
    groups.add(newGroup);
    selectedGroupKey.value = newGroup.key;
    await onReload();
  }

  Future<void> updateLocalGroup(String id, String name, List<int> mids) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final locals = _readLocalGroups();
    final idx = locals.indexWhere((e) => e.localId == id);
    if (idx == -1) return;
    final updated = DynamicGroupItem.local(id: id, name: trimmed, mids: mids);
    locals[idx] = updated;
    await _saveLocalGroups(locals);

    final gIdx = groups.indexWhere((e) => e.key == updated.key);
    if (gIdx != -1) {
      groups[gIdx] = updated;
    }
    if (selectedGroupKey.value == updated.key) {
      await onReload();
    }
  }

  Future<void> deleteLocalGroup(String id) async {
    final key = 'local:$id';
    final locals = _readLocalGroups()..removeWhere((e) => e.localId == id);
    await _saveLocalGroups(locals);
    groups.removeWhere((e) => e.key == key);
    if (selectedGroupKey.value == key) {
      selectedGroupKey.value = groups.firstOrNull?.key;
      if (selectedGroupKey.value != null) {
        await onReload();
      } else {
        hasMoreRaw.value = false;
        loadingState.value = const Success(<DynamicItemModel>[]);
      }
    }
  }

  Future<LoadingState<List<FollowItemModel>>> loadFollowingsForPicker({
    bool forceRefresh = false,
  }) async {
    if (!Accounts.main.isLogin) {
      return const Error('请先登录后再从关注列表选择 UP 主');
    }
    if (!forceRefresh && _cachedFollowings != null) {
      return Success(_cachedFollowings!);
    }

    final result = <FollowItemModel>[];
    final seenMids = <int>{};
    final vmid = Accounts.main.mid;

    for (var pn = 1; pn <= _maxMemberPages; pn++) {
      final res = await FollowHttp.followings(
        vmid: vmid,
        pn: pn,
        ps: _memberPageSize,
        orderType: 'attention',
      );
      switch (res) {
        case Success(:final response):
          final list = response.list;
          if (list == null || list.isEmpty) {
            _cachedFollowings = result;
            return Success(result);
          }
          for (final item in list) {
            if (item.mid != 0 && seenMids.add(item.mid)) {
              result.add(item);
            }
          }
          if (list.length < _memberPageSize ||
              (response.total != null && result.length >= response.total!)) {
            _cachedFollowings = result;
            return Success(result);
          }
        case Error(:final errMsg):
          if (result.isNotEmpty) {
            _cachedFollowings = result;
            return Success(result);
          }
          return Error(errMsg);
        case Loading():
          return const Error(null);
      }
    }

    _cachedFollowings = result;
    return Success(result);
  }

  Future<LoadingState<Set<int>>> _resolveGroupMids(
    DynamicGroupItem group,
  ) async {
    if (group.isLocal) {
      return Success(group.mids.toSet());
    }
    final tagid = group.tagid;
    if (tagid == null) {
      return const Success(<int>{});
    }
    final cached = _biliTagMidsCache[tagid];
    if (cached != null) {
      return Success(cached);
    }

    final mids = <int>{};
    final ownerMid = Accounts.main.mid;
    for (var pn = 1; pn <= _maxMemberPages; pn++) {
      final res = await MemberHttp.followUpGroup(
        mid: ownerMid,
        tagid: tagid,
        pn: pn,
        ps: _memberPageSize,
      );
      switch (res) {
        case Success(:final response):
          final list = response.list;
          if (list == null || list.isEmpty) {
            _biliTagMidsCache[tagid] = mids;
            return Success(mids);
          }
          for (final item in list) {
            if (item.mid != 0) mids.add(item.mid);
          }
          if (list.length < _memberPageSize) {
            _biliTagMidsCache[tagid] = mids;
            return Success(mids);
          }
        case Error(:final errMsg):
          return Error(errMsg);
        case Loading():
          return const Error(null);
      }
    }

    _biliTagMidsCache[tagid] = mids;
    return Success(mids);
  }

  @override
  Future<void> queryData([bool isRefresh = true]) async {
    if (isLoading || (!isRefresh && isEnd)) return;
    final group = currentGroup;
    if (group == null) {
      hasMoreRaw.value = false;
      loadingState.value = const Success(<DynamicItemModel>[]);
      return;
    }

    isLoading = true;
    final gen = _loadGen;

    final midsRes = await _resolveGroupMids(group);
    if (gen != _loadGen) {
      isLoading = false;
      return;
    }

    final Set<int> targetMids;
    switch (midsRes) {
      case Success(:final response):
        targetMids = response;
      case Error(:final errMsg):
        if (isRefresh) loadingState.value = Error(errMsg);
        isLoading = false;
        return;
      case Loading():
        isLoading = false;
        return;
    }

    if (targetMids.isEmpty) {
      isEnd = true;
      hasMoreRaw.value = false;
      loadingState.value = const Success(<DynamicItemModel>[]);
      isLoading = false;
      return;
    }

    final collected = <DynamicItemModel>[];
    final seenIds = <dynamic>{
      if (!isRefresh && loadingState.value.dataOrNull != null)
        ...loadingState.value.dataOrNull!.map((e) => e.idStr),
    };

    var scannedPages = 0;
    var lastError = '';
    while (scannedPages < _maxScanPages) {
      if (gen != _loadGen) {
        isLoading = false;
        return;
      }
      final res = await DynamicsHttp.followDynamic(
        offset: _rawOffset,
        type: DynamicsTabType.all,
        tempBannedList: dynamicsController.tempBannedList,
      );
      if (gen != _loadGen) {
        isLoading = false;
        return;
      }

      switch (res) {
        case Success(:final response):
          scannedPages++;
          _rawOffset = response.offset;
          hasMoreRaw.value =
              response.hasMore == true &&
              _rawOffset != null &&
              _rawOffset!.isNotEmpty;
          isEnd = !hasMoreRaw.value;

          final items = response.items;
          if (items != null) {
            for (final item in items) {
              final authorMid = item.modules.moduleAuthor?.mid;
              if (authorMid != null &&
                  targetMids.contains(authorMid) &&
                  (item.idStr == null || seenIds.add(item.idStr))) {
                collected.add(item);
              }
            }
          }
        case Error(:final errMsg):
          lastError = errMsg ?? '加载失败';
          scannedPages = _maxScanPages;
        case Loading():
          scannedPages = _maxScanPages;
      }

      if (collected.length >= _targetMinItems || !hasMoreRaw.value) {
        break;
      }
    }

    if (gen != _loadGen) {
      isLoading = false;
      return;
    }

    if (lastError.isNotEmpty && collected.isEmpty) {
      if (isRefresh) {
        loadingState.value = Error(lastError);
      } else {
        SmartDialog.showToast(lastError);
      }
      isLoading = false;
      return;
    }

    if (isRefresh) {
      loadingState.value = Success(collected);
    } else if (loadingState.value case Success(:final response)) {
      if (collected.isNotEmpty) {
        response!.addAll(collected);
        loadingState.refresh();
      }
    }
    isLoading = false;
  }

  @override
  String? canStartDateJump() {
    if (currentGroup == null) {
      return '请先选择或创建分组';
    }
    return null;
  }

  @override
  Future<int?> fetchNextPageForDateJump() async {
    final group = currentGroup;
    if (group == null || isEnd || isLoading) return null;

    isLoading = true;
    final gen = _loadGen;
    try {
      final midsRes = await _resolveGroupMids(group);
      if (gen != _loadGen) return null;

      final Set<int> targetMids;
      if (midsRes case Success(:final response)) {
        targetMids = response;
      } else {
        isEnd = true;
        return null;
      }

      if (targetMids.isEmpty) {
        isEnd = true;
        hasMoreRaw.value = false;
        return null;
      }

      final res = await DynamicsHttp.followDynamic(
        offset: _rawOffset,
        type: DynamicsTabType.all,
        tempBannedList: dynamicsController.tempBannedList,
      );
      if (gen != _loadGen) return null;

      if (res case Success(:final response)) {
        _rawOffset = response.offset;
        hasMoreRaw.value =
            response.hasMore == true &&
            _rawOffset != null &&
            _rawOffset!.isNotEmpty;
        isEnd = !hasMoreRaw.value;

        final items = response.items;
        if (items != null && items.isNotEmpty) {
          final existing = loadingState.value.dataOrNull;
          final seenIds = <dynamic>{
            if (existing != null) ...existing.map((e) => e.idStr),
          };
          final matched = <DynamicItemModel>[];
          for (final item in items) {
            final authorMid = item.modules.moduleAuthor?.mid;
            if (authorMid != null &&
                targetMids.contains(authorMid) &&
                (item.idStr == null || seenIds.add(item.idStr))) {
              matched.add(item);
            }
          }
          if (matched.isNotEmpty) {
            if (loadingState.value case Success(:final response)) {
              response!.addAll(matched);
              loadingState.refresh();
            } else {
              loadingState.value = Success(matched);
            }
          }
          return DynamicsDateJumpMixin.findOldestTs(items);
        }
        return null;
      } else {
        isEnd = true;
        return null;
      }
    } finally {
      isLoading = false;
    }
  }

  @override
  Future<LoadingState<DynamicsDataModel>> customGetData() =>
      DynamicsHttp.followDynamic(
        offset: _rawOffset,
        type: DynamicsTabType.all,
        tempBannedList: dynamicsController.tempBannedList,
      );

  @override
  Future<void> onRefresh() {
    _loadGen++;
    isLoading = false;
    _rawOffset = null;
    hasMoreRaw.value = false;
    final skipCacheClear = _skipNextTagCacheClear;
    _skipNextTagCacheClear = false;
    final group = currentGroup;
    if (!skipCacheClear &&
        group != null &&
        !group.isLocal &&
        group.tagid != null) {
      _biliTagMidsCache.remove(group.tagid);
    }
    return super.onRefresh();
  }

  @override
  Future<void> onReload() {
    _loadGen++;
    isLoading = false;
    _rawOffset = null;
    hasMoreRaw.value = false;
    scrollController.jumpToTop();
    return super.onReload();
  }

  Future<void> onRemove(int index, dynamic dynamicId) async {
    final res = await MsgHttp.removeDynamic(dynIdStr: dynamicId);
    if (res.isSuccess) {
      loadingState
        ..value.data!.removeAt(index)
        ..refresh();
      SmartDialog.showToast('删除成功');
    } else {
      res.toast();
    }
  }

  void onBlock(int index) {
    loadingState
      ..value.data!.removeAt(index)
      ..refresh();
  }

  void onUnfold(DynamicItemModel item, int index) {
    try {
      final list = loadingState.value.data!;
      final ids = item.modules.moduleFold!.ids!;
      final flag = index + ids.length + 1;
      for (int i = index + 1; i < flag; i++) {
        list[i].visible = true;
      }
      item.modules.moduleFold = null;
      loadingState.refresh();
    } catch (_) {}
  }

  @override
  void onChangeAccount(bool isLogin) {
    _biliTagMidsCache.clear();
    _cachedFollowings = null;
    loadGroups(refreshDynamics: true);
  }
}
