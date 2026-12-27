import 'dart:async';

import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/dynamics/result.dart';
import 'package:PiliPlus/pages/common/common_list_controller.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// Shared date-jump capability for dynamics list controllers
/// ([DynamicsTabController] and [DynamicsGroupController]).
mixin DynamicsDateJumpMixin
    on CommonListController<DynamicsDataModel, DynamicItemModel> {
  static const int maxDateJumpPages = 50;
  static const int _deepJumpSliceThreshold = 60;

  final RxnInt highlightedIndex = RxnInt();
  final RxInt skippedHeadCount = 0.obs;
  List<DynamicItemModel> _skippedHeadItems = const <DynamicItemModel>[];
  GlobalKey targetItemKey = GlobalKey();
  Timer? _highlightTimer;

  bool isDateJumping = false;
  int _lastBuiltIndex = -1;

  /// Called from the list itemBuilder so the scroll locator can observe
  /// which index range is currently being built by the sliver.
  void notifyItemBuilt(int index) {
    if (isDateJumping) {
      _lastBuiltIndex = index;
    }
  }

  void clearSkippedHead() {
    if (_skippedHeadItems.isNotEmpty || skippedHeadCount.value != 0) {
      _skippedHeadItems = const <DynamicItemModel>[];
      skippedHeadCount.value = 0;
    }
  }

  Future<void> restoreSkippedHead() async {
    if (_skippedHeadItems.isEmpty) {
      skippedHeadCount.value = 0;
      return;
    }
    final current = loadingState.value.dataOrNull ?? const <DynamicItemModel>[];
    final restored = <DynamicItemModel>[..._skippedHeadItems, ...current];
    _skippedHeadItems = const <DynamicItemModel>[];
    skippedHeadCount.value = 0;
    highlightedIndex.value = null;
    loadingState.value = Success(restored);
    await _waitNextFrame();
    if (scrollController.hasClients) {
      scrollController.jumpTo(0);
    }
  }

  @override
  Future<void> onRefresh() {
    clearSkippedHead();
    return super.onRefresh();
  }

  @override
  Future<void> onReload() {
    clearSkippedHead();
    return super.onReload();
  }

  /// Optional precondition check before starting a date jump.
  /// Return a non-null error message to abort and toast.
  String? canStartDateJump() => null;

  /// Fetches a single additional page of dynamics and appends it to
  /// [loadingState]. Returns the oldest non-pinned `pubTs` (in seconds)
  /// observed on that raw page, or `null` if unavailable.
  Future<int?> fetchNextPageForDateJump();

  static bool isPinnedItem(DynamicItemModel item) =>
      item.modules.moduleTag?.text == '置顶';

  static int? itemPubTs(DynamicItemModel item) =>
      item.modules.moduleAuthor?.pubTs;

  static int? findTargetIndex(List<DynamicItemModel> list, int targetEndTs) {
    for (int i = 0; i < list.length; i++) {
      final item = list[i];
      if (isPinnedItem(item)) continue;
      final ts = itemPubTs(item);
      if (ts != null && ts <= targetEndTs) {
        return i;
      }
    }
    return null;
  }

  static int? findOldestTs(List<DynamicItemModel> list) {
    for (int i = list.length - 1; i >= 0; i--) {
      final item = list[i];
      if (isPinnedItem(item)) continue;
      final ts = itemPubTs(item);
      if (ts != null) return ts;
    }
    return null;
  }

  static String formatDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static String formatTsDate(int ts) =>
      formatDate(DateTime.fromMillisecondsSinceEpoch(ts * 1000));

  Future<void> jumpToDate(BuildContext context, DateTime targetDate) async {
    if (isDateJumping) return;

    final err = canStartDateJump();
    if (err != null) {
      SmartDialog.showToast(err);
      return;
    }

    if (loadingState.value case Error(:final errMsg)) {
      SmartDialog.showToast(errMsg ?? '当前列表加载失败，请先刷新');
      return;
    }

    final targetStartTs =
        DateTime(targetDate.year, targetDate.month, targetDate.day)
            .millisecondsSinceEpoch ~/
        1000;
    final targetEndTs =
        DateTime(targetDate.year, targetDate.month, targetDate.day, 23, 59, 59)
            .millisecondsSinceEpoch ~/
        1000;

    isDateJumping = true;
    try {
      // Wait briefly if an initial load is still in progress.
      if (loadingState.value is Loading && isLoading) {
        var waited = 0;
        while (isLoading && waited < 40) {
          await Future.delayed(const Duration(milliseconds: 100));
          waited++;
        }
      }

      var list = loadingState.value.dataOrNull ?? <DynamicItemModel>[];
      var foundIndex = findTargetIndex(list, targetEndTs);
      int? lastSeenTs = findOldestTs(list);
      var pagesLoaded = 0;
      var cancelled = false;

      if (foundIndex == null && !isEnd) {
        final progressPages = ValueNotifier<int>(0);
        final progressDate = ValueNotifier<String>(
          lastSeenTs != null ? formatTsDate(lastSeenTs) : '加载中...',
        );
        var dialogOpen = false;
        BuildContext? dialogCtxRef;

        if (context.mounted) {
          dialogOpen = true;
          showDialog<void>(
            context: context,
            useRootNavigator: true,
            barrierDismissible: false,
            builder: (dialogCtx) {
              dialogCtxRef = dialogCtx;
              return PopScope(
                canPop: false,
                child: AlertDialog(
                  title: Text('正在跳转到 ${formatDate(targetDate)}'),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const LinearProgressIndicator(),
                      const SizedBox(height: 16),
                      ValueListenableBuilder<int>(
                        valueListenable: progressPages,
                        builder: (_, pages, _) =>
                            Text('已翻阅 $pages / $maxDateJumpPages 页'),
                      ),
                      const SizedBox(height: 6),
                      ValueListenableBuilder<String>(
                        valueListenable: progressDate,
                        builder: (_, dateStr, _) => Text(
                          '当前已加载至：$dateStr',
                          style: TextStyle(
                            fontSize: 13,
                            color: Theme.of(dialogCtx).colorScheme.outline,
                          ),
                        ),
                      ),
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () {
                        cancelled = true;
                        if (dialogOpen) {
                          dialogOpen = false;
                          Navigator.of(dialogCtx, rootNavigator: true).pop();
                        }
                      },
                      child: const Text('取消'),
                    ),
                  ],
                ),
              );
            },
          ).whenComplete(() {
            dialogOpen = false;
            dialogCtxRef = null;
          });
        }

        try {
          while (!cancelled && pagesLoaded < maxDateJumpPages && !isEnd) {
            final pageOldestTs = await fetchNextPageForDateJump();
            if (cancelled) break;

            pagesLoaded++;
            progressPages.value = pagesLoaded;

            list = loadingState.value.dataOrNull ?? <DynamicItemModel>[];
            final oldest = pageOldestTs ?? findOldestTs(list);
            if (oldest != null) {
              lastSeenTs = oldest;
              progressDate.value = formatTsDate(oldest);
            }

            foundIndex = findTargetIndex(list, targetEndTs);
            if (foundIndex != null) break;

            if (!isEnd && pagesLoaded < maxDateJumpPages) {
              await Future.delayed(const Duration(milliseconds: 220));
            }
          }
        } finally {
          if (dialogOpen) {
            dialogOpen = false;
            final ctxToPop = dialogCtxRef ?? (context.mounted ? context : null);
            if (ctxToPop != null && ctxToPop.mounted) {
              Navigator.of(ctxToPop, rootNavigator: true).maybePop();
            }
          }
          progressPages.dispose();
          progressDate.dispose();
        }
      }

      if (cancelled) {
        SmartDialog.showToast('已取消跳转');
        return;
      }

      list = loadingState.value.dataOrNull ?? <DynamicItemModel>[];
      if (list.isEmpty) {
        SmartDialog.showToast('暂无动态可跳转');
        return;
      }

      if (foundIndex != null) {
        final targetTs = itemPubTs(list[foundIndex]);
        final scrollIdx = _applyDeepJumpWindowIfNeeded(list, foundIndex);
        await _scrollAndHighlight(scrollIdx, loadingState.value.dataOrNull?.length ?? list.length);
        if (targetTs != null) {
          final actualDate = formatTsDate(targetTs);
          if (targetTs >= targetStartTs && targetTs <= targetEndTs) {
            SmartDialog.showToast('已定位到 $actualDate');
          } else {
            SmartDialog.showToast('目标日期无动态，已定位到最近的 $actualDate');
          }
        } else {
          SmartDialog.showToast('已定位到目标位置');
        }
      } else {
        final fallbackIdx = list.length - 1;
        final oldestTs = lastSeenTs ?? itemPubTs(list[fallbackIdx]);
        final scrollIdx = _applyDeepJumpWindowIfNeeded(list, fallbackIdx);
        await _scrollAndHighlight(scrollIdx, loadingState.value.dataOrNull?.length ?? list.length);
        final oldestStr = oldestTs != null
            ? formatTsDate(oldestTs)
            : '未知日期';
        if (isEnd) {
          SmartDialog.showToast('已加载全部动态，最早为 $oldestStr');
        } else {
          SmartDialog.showToast(
            '已达 $maxDateJumpPages 页上限，当前仅加载至 $oldestStr',
          );
        }
      }
    } finally {
      isDateJumping = false;
    }
  }

  /// When jumping deep into a long list (especially in waterfall/masonry grid),
  /// slicing off the top items prevents SliverMasonryGrid from synchronously
  /// laying out hundreds of rich cards and triggering OOM/ANR crashes.
  int _applyDeepJumpWindowIfNeeded(
    List<DynamicItemModel> list,
    int targetIndex,
  ) {
    if (targetIndex <= _deepJumpSliceThreshold) {
      return targetIndex;
    }
    final sliceStart = (targetIndex - 4).clamp(0, list.length - 1);
    if (sliceStart <= 0) return targetIndex;
    _skippedHeadItems = [
      ..._skippedHeadItems,
      ...list.sublist(0, sliceStart),
    ];
    skippedHeadCount.value = _skippedHeadItems.length;
    loadingState.value = Success(list.sublist(sliceStart));
    return targetIndex - sliceStart;
  }

  Future<void> _waitNextFrame() {
    final completer = Completer<void>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!completer.isCompleted) completer.complete();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
    return completer.future.timeout(
      const Duration(milliseconds: 200),
      onTimeout: () {},
    );
  }

  Future<void> _scrollAndHighlight(int targetIndex, int totalCount) async {
    _highlightTimer?.cancel();
    targetItemKey = GlobalKey();
    highlightedIndex.value = targetIndex;

    // Wait for the widget tree to rebuild with the new highlight & key.
    await _waitNextFrame();

    if (scrollController.hasClients) {
      if (targetItemKey.currentContext != null) {
        await Scrollable.ensureVisible(
          targetItemKey.currentContext!,
          duration: const Duration(milliseconds: 280),
          alignment: 0.08,
          curve: Curves.easeOutCubic,
        );
      } else if (targetIndex >= totalCount - 1) {
        // Fast-path when landing on the last item: jump directly to bottom
        // instead of binary-searching across a multi-page sliver/masonry grid.
        for (int i = 0; i < 3; i++) {
          if (!scrollController.hasClients) break;
          final maxExtent = scrollController.position.maxScrollExtent;
          if ((scrollController.position.pixels - maxExtent).abs() > 1) {
            scrollController.jumpTo(maxExtent);
            await _waitNextFrame();
          }
          final ctx = targetItemKey.currentContext;
          if (ctx != null && ctx.mounted) {
            await Scrollable.ensureVisible(
              ctx,
              duration: const Duration(milliseconds: 220),
              alignment: 0.08,
              curve: Curves.easeOutCubic,
            );
            break;
          }
        }
      } else if (totalCount > 1) {
        double low = 0;
        double high = scrollController.position.maxScrollExtent;
        double guess = (targetIndex / (totalCount - 1)) * high;

        for (int attempt = 0; attempt < 14; attempt++) {
          if (!scrollController.hasClients) break;
          final maxExtent = scrollController.position.maxScrollExtent;
          if (maxExtent > high) high = maxExtent;
          guess = guess.clamp(0.0, maxExtent);

          _lastBuiltIndex = -1;
          scrollController.jumpTo(guess);
          await _waitNextFrame();

          final ctx = targetItemKey.currentContext;
          if (ctx != null && ctx.mounted) {
            await Scrollable.ensureVisible(
              ctx,
              duration: const Duration(milliseconds: 220),
              alignment: 0.08,
              curve: Curves.easeOutCubic,
            );
            break;
          }

          if (_lastBuiltIndex == -1) {
            // No new item built at this offset; shift towards midpoint or target.
            final viewport = scrollController.position.viewportDimension;
            final delta = targetIndex > totalCount / 2
                ? viewport * 0.8
                : -viewport * 0.8;
            final next = (guess + delta).clamp(0.0, maxExtent);
            if ((next - guess).abs() < 1) break;
            guess = next;
          } else if (_lastBuiltIndex < targetIndex) {
            low = guess;
            guess = (low + high) / 2;
          } else {
            high = guess;
            guess = (low + high) / 2;
          }

          if ((high - low).abs() < 24) break;
        }
      }
    }

    _highlightTimer = Timer(const Duration(milliseconds: 2500), () {
      if (highlightedIndex.value == targetIndex) {
        highlightedIndex.value = null;
      }
    });
  }

  @override
  void onClose() {
    _highlightTimer?.cancel();
    super.onClose();
  }
}

/// Bottom sheet offering quick relative dates and a custom calendar picker.
Future<DateTime?> showDynamicsDateJumpPicker(BuildContext context) async {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);

  final quickOptions = <(String, DateTime)>[
    ('昨天', today.subtract(const Duration(days: 1))),
    ('3 天前', today.subtract(const Duration(days: 3))),
    ('1 周前', today.subtract(const Duration(days: 7))),
    ('1 月前', DateTime(today.year, today.month - 1, today.day)),
  ];

  final result = await showModalBottomSheet<Object>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetCtx) {
      final colorScheme = ColorScheme.of(sheetCtx);
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '跳转到指定日期',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              '保留上方已加载动态，自动定位到所选日期附近（单次最多翻阅 ${DynamicsDateJumpMixin.maxDateJumpPages} 页）',
              style: TextStyle(fontSize: 12, color: colorScheme.outline),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (label, date) in quickOptions)
                  ActionChip(
                    avatar: const Icon(Icons.history, size: 16),
                    label: Text(
                      '$label (${date.month}-${date.day})',
                    ),
                    onPressed: () => Navigator.of(sheetCtx).pop(date),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => Navigator.of(sheetCtx).pop('custom'),
                icon: const Icon(Icons.calendar_month_outlined, size: 18),
                label: const Text('选择具体日期'),
              ),
            ),
          ],
        ),
      );
    },
  );

  if (result == null) return null;
  if (result is DateTime) return result;
  if (result == 'custom' && context.mounted) {
    return showDatePicker(
      context: context,
      initialDate: today,
      firstDate: DateTime(2015, 1, 1),
      lastDate: today,
      helpText: '选择要跳转的日期',
    );
  }
  return null;
}

/// Compact banner shown when deep date-jump folded earlier newer dynamics.
class DateJumpFoldedHeadBanner extends StatelessWidget {
  const DateJumpFoldedHeadBanner({
    super.key,
    required this.skippedCount,
    required this.onRestore,
  });

  final int skippedCount;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Material(
        color: colorScheme.secondaryContainer.withValues(alpha: 0.7),
        borderRadius: const BorderRadius.all(Radius.circular(10)),
        child: InkWell(
          borderRadius: const BorderRadius.all(Radius.circular(10)),
          onTap: onRestore,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Icon(
                  Icons.unfold_more_rounded,
                  size: 18,
                  color: colorScheme.onSecondaryContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '已折叠上方 $skippedCount 条较新动态（防卡顿）',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
                Text(
                  '点击恢复',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.primary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Wraps a dynamic card to show a brief highlight border when jumped to.
class DateJumpHighlightWrapper extends StatelessWidget {
  const DateJumpHighlightWrapper({
    super.key,
    required this.isHighlighted,
    required this.child,
  });

  final bool isHighlighted;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOut,
      foregroundDecoration: BoxDecoration(
        borderRadius: const BorderRadius.all(Radius.circular(10)),
        border: Border.all(
          color: isHighlighted ? colorScheme.primary : Colors.transparent,
          width: 2,
        ),
        color: isHighlighted
            ? colorScheme.primaryContainer.withValues(alpha: 0.16)
            : Colors.transparent,
      ),
      child: child,
    );
  }
}
