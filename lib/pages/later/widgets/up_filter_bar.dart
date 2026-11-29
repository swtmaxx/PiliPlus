import 'package:PiliPlus/common/widgets/image/network_img_layer.dart';
import 'package:PiliPlus/pages/later/base_controller.dart';
import 'package:PiliPlus/pages/later/controller.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class LaterUpFilterBar extends StatelessWidget {
  const LaterUpFilterBar({
    super.key,
    required this.controller,
  });

  final LaterController controller;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Obx(() {
      final upList = controller.upList;
      if (upList.isEmpty) {
        return const SizedBox.shrink();
      }
      final selectedMid = controller.baseCtr.selectedUpMid.value;
      final showExpandChip =
          !controller.isAllLoaded.value &&
          !controller.laterViewType.isLocalFilter;
      final isExpanding = controller.isExpandingAll.value;

      return SizedBox(
        height: 44,
        child: ListView.separated(
          scrollDirection: .horizontal,
          padding: const .symmetric(horizontal: 12, vertical: 6),
          itemCount: upList.length + 1 + (showExpandChip ? 1 : 0),
          separatorBuilder: (_, _) => const SizedBox(width: 6),
          itemBuilder: (context, index) {
            if (index == 0) {
              return _FilterChipPill(
                label: '全部',
                selected: selectedMid == null,
                colorScheme: colorScheme,
                onTap: () => controller.selectUpMid(null),
              );
            }
            if (showExpandChip && index == 1) {
              return _FilterChipPill(
                label: isExpanding ? '加载中...' : '展开全部',
                selected: false,
                colorScheme: colorScheme,
                leading: isExpanding
                    ? SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colorScheme.primary,
                        ),
                      )
                    : Icon(
                        Icons.unfold_more,
                        size: 16,
                        color: colorScheme.primary,
                      ),
                textColor: colorScheme.primary,
                onTap: isExpanding ? null : controller.loadAllRemaining,
              );
            }
            final upIndex = index - 1 - (showExpandChip ? 1 : 0);
            final up = upList[upIndex];
            final isSelected = selectedMid == up.mid;
            return _FilterChipPill(
              label: up.name,
              count: up.count,
              selected: isSelected,
              colorScheme: colorScheme,
              leading: up.face?.isNotEmpty == true
                  ? NetworkImgLayer(
                      src: up.face,
                      width: 20,
                      height: 20,
                      type: .avatar,
                    )
                  : Icon(
                      up.mid == LaterBaseController.pgcFilterMid
                          ? Icons.movie_outlined
                          : Icons.person_outline,
                      size: 16,
                      color: isSelected
                          ? colorScheme.onSecondaryContainer
                          : colorScheme.onSurfaceVariant,
                    ),
              onTap: () => controller.selectUpMid(up.mid),
            );
          },
        ),
      );
    });
  }
}

class _FilterChipPill extends StatelessWidget {
  const _FilterChipPill({
    required this.label,
    this.count,
    required this.selected,
    required this.colorScheme,
    this.leading,
    this.textColor,
    this.onTap,
  });

  final String label;
  final int? count;
  final bool selected;
  final ColorScheme colorScheme;
  final Widget? leading;
  final Color? textColor;
  final VoidCallback? onTap;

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
                const SizedBox(width: 5),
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
