import 'package:PiliPlus/common/widgets/flutter/refresh_indicator.dart';
import 'package:PiliPlus/common/widgets/loading_widget/http_error.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/dynamics/result.dart';
import 'package:PiliPlus/pages/dynamics/widgets/date_jump.dart';
import 'package:PiliPlus/pages/dynamics/widgets/dynamic_panel.dart';
import 'package:PiliPlus/pages/dynamics_group/controller.dart';
import 'package:PiliPlus/pages/dynamics_group/model.dart';
import 'package:PiliPlus/pages/dynamics_group/widgets/group_edit_dialog.dart';
import 'package:PiliPlus/utils/extension/get_ext.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/waterfall.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class DynamicsGroupPage extends StatefulWidget {
  const DynamicsGroupPage({super.key});

  @override
  State<DynamicsGroupPage> createState() => _DynamicsGroupPageState();
}

class _DynamicsGroupPageState extends State<DynamicsGroupPage>
    with AutomaticKeepAliveClientMixin, DynMixin {
  late final DynamicsGroupController controller;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    controller = Get.putOrFind(DynamicsGroupController.new);
    super.initState();
  }

  Future<void> _onRefresh() {
    return controller.onRefresh();
  }

  void _openEditDialog([DynamicGroupItem? group]) {
    DynamicGroupEditDialog.show(
      context,
      controller: controller,
      editingGroup: group,
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colorScheme = ColorScheme.of(context);
    return Column(
      children: [
        _buildGroupBar(colorScheme),
        Expanded(
          child: refreshIndicator(
            key: controller.refreshKey,
            onRefresh: _onRefresh,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              controller: controller.scrollController,
              slivers: [
                Obx(() {
                  final skipped = controller.skippedHeadCount.value;
                  if (skipped <= 0) {
                    return const SliverToBoxAdapter(child: SizedBox.shrink());
                  }
                  return SliverToBoxAdapter(
                    child: DateJumpFoldedHeadBanner(
                      skippedCount: skipped,
                      onRestore: controller.restoreSkippedHead,
                    ),
                  );
                }),
                SliverPadding(
                  padding: const EdgeInsets.only(bottom: 100),
                  sliver: buildPage(
                    Obx(
                      () => _buildBody(
                        controller.loadingState.value,
                        colorScheme,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildGroupBar(ColorScheme colorScheme) {
    return Obx(() {
      final groups = controller.groups;
      final selectedKey = controller.selectedGroupKey.value;
      final isLoadingGroups = controller.isLoadingGroups.value;
      return SizedBox(
        height: 44,
        child: ListView.separated(
          scrollDirection: .horizontal,
          padding: const .symmetric(horizontal: 12, vertical: 6),
          itemCount: groups.length + 1 + (isLoadingGroups && groups.isEmpty ? 1 : 0),
          separatorBuilder: (_, _) => const SizedBox(width: 6),
          itemBuilder: (context, index) {
            if (index == 0) {
              return _GroupPill(
                label: '新建',
                selected: false,
                colorScheme: colorScheme,
                textColor: colorScheme.primary,
                leading: Icon(
                  Icons.add,
                  size: 16,
                  color: colorScheme.primary,
                ),
                onTap: () => _openEditDialog(),
              );
            }
            if (isLoadingGroups && groups.isEmpty) {
              return const Center(
                child: Padding(
                  padding: .symmetric(horizontal: 8),
                  child: SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              );
            }
            final group = groups[index - 1];
            final isSelected = group.key == selectedKey;
            return _GroupPill(
              label: group.name,
              count: group.count,
              selected: isSelected,
              colorScheme: colorScheme,
              leading: group.isLocal
                  ? Icon(
                      Icons.folder_outlined,
                      size: 15,
                      color: isSelected
                          ? colorScheme.onSecondaryContainer
                          : colorScheme.onSurfaceVariant,
                    )
                  : null,
              onTap: () => controller.selectGroup(group.key),
              onLongPress: group.isLocal ? () => _openEditDialog(group) : null,
            );
          },
        ),
      );
    });
  }

  Widget _buildBody(
    LoadingState<List<DynamicItemModel>?> loadingState,
    ColorScheme colorScheme,
  ) {
    final currentGroup = controller.currentGroup;
    if (currentGroup == null && !controller.isLoadingGroups.value) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: Center(
          child: Column(
            mainAxisSize: .min,
            children: [
              Text(
                '暂无分组，点击上方「新建」创建本地动态分组',
                style: TextStyle(color: colorScheme.outline),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () => _openEditDialog(),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('新建本地分组'),
              ),
            ],
          ),
        ),
      );
    }

    return switch (loadingState) {
      Loading() => dynSkeleton,
      Success(:final response) =>
        response != null && response.isNotEmpty
            ? GlobalData().dynamicsWaterfallFlow
                  ? SliverMasonryGrid(
                      crossAxisSpacing: 4,
                      gridDelegate: dynGridDelegate,
                      delegate: SliverChildBuilderDelegate(
                        (context, index) => _itemBuilder(response, index),
                        childCount: response.length,
                      ),
                    )
                  : SliverList.builder(
                      itemBuilder: (context, index) =>
                          _itemBuilder(response, index),
                      itemCount: response.length,
                    )
            : SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Column(
                    mainAxisSize: .min,
                    children: [
                      Text(
                        controller.hasMoreRaw.value
                            ? '最近动态中暂无该分组的内容'
                            : '该分组暂无动态',
                        style: TextStyle(color: colorScheme.outline),
                      ),
                      const SizedBox(height: 12),
                      if (controller.hasMoreRaw.value)
                        FilledButton.tonal(
                          onPressed: controller.onLoadMore,
                          child: const Text('继续往后查找'),
                        )
                      else
                        TextButton(
                          onPressed: controller.onReload,
                          child: const Text('重新加载'),
                        ),
                    ],
                  ),
                ),
              ),
      Error(:final errMsg) => HttpError(
        errMsg: errMsg,
        onReload: controller.onReload,
      ),
    };
  }

  Widget _itemBuilder(List<DynamicItemModel> list, int index) {
    controller.notifyItemBuilt(index);
    if (index == list.length - 1 && !controller.isDateJumping) {
      controller.onLoadMore();
    }
    final item = list[index];
    final panel = DynamicPanel(
      item: item,
      onRemove: (idStr) => controller.onRemove(index, idStr),
      onBlock: () => controller.onBlock(index),
      onUnfold: () => controller.onUnfold(item, index),
    );
    return Obx(() {
      final isHighlighted = controller.highlightedIndex.value == index;
      return DateJumpHighlightWrapper(
        key: isHighlighted ? controller.targetItemKey : null,
        isHighlighted: isHighlighted,
        child: panel,
      );
    });
  }
}

class _GroupPill extends StatelessWidget {
  const _GroupPill({
    required this.label,
    this.count,
    required this.selected,
    required this.colorScheme,
    this.leading,
    this.textColor,
    this.onTap,
    this.onLongPress,
  });

  final String label;
  final int? count;
  final bool selected;
  final ColorScheme colorScheme;
  final Widget? leading;
  final Color? textColor;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final fgColor =
        textColor ??
        (selected
            ? colorScheme.onSecondaryContainer
            : colorScheme.onSurfaceVariant);
    const radius = BorderRadius.all(Radius.circular(16));
    return Material(
      color: selected
          ? colorScheme.secondaryContainer
          : colorScheme.onInverseSurface,
      borderRadius: radius,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        onSecondaryTap: PlatformUtils.isMobile ? null : onLongPress,
        borderRadius: radius,
        child: Container(
          padding: const .symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: radius,
            border: selected
                ? Border.all(
                    color: colorScheme.primary.withValues(alpha: 0.35),
                  )
                : null,
          ),
          child: Row(
            mainAxisSize: .min,
            children: [
              if (leading != null) ...[
                leading!,
                const SizedBox(width: 4),
              ],
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 110),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: .ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.2,
                    color: fgColor,
                    fontWeight: selected ? FontWeight.w500 : null,
                  ),
                ),
              ),
              if (count != null)
                Text(
                  ' ($count)',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.2,
                    color: fgColor.withValues(alpha: 0.8),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
