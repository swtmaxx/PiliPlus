import 'package:PiliPlus/common/widgets/dialog/dialog.dart';
import 'package:PiliPlus/common/widgets/image/network_img_layer.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models_new/follow/list.dart';
import 'package:PiliPlus/pages/dynamics_group/controller.dart';
import 'package:PiliPlus/pages/dynamics_group/model.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class DynamicGroupEditDialog extends StatefulWidget {
  const DynamicGroupEditDialog({
    super.key,
    required this.controller,
    this.editingGroup,
  });

  final DynamicsGroupController controller;
  final DynamicGroupItem? editingGroup;

  static Future<void> show(
    BuildContext context, {
    required DynamicsGroupController controller,
    DynamicGroupItem? editingGroup,
  }) {
    return showDialog(
      context: context,
      builder: (_) => DynamicGroupEditDialog(
        controller: controller,
        editingGroup: editingGroup,
      ),
    );
  }

  @override
  State<DynamicGroupEditDialog> createState() => _DynamicGroupEditDialogState();
}

class _DynamicGroupEditDialogState extends State<DynamicGroupEditDialog> {
  late final TextEditingController _nameCtr;
  late final TextEditingController _searchCtr;
  late final Set<int> _selectedMids;

  LoadingState<List<FollowItemModel>> _followingsState = LoadingState.loading();
  String _keyword = '';

  bool get _isEditing => widget.editingGroup != null;

  @override
  void initState() {
    super.initState();
    _nameCtr = TextEditingController(text: widget.editingGroup?.name ?? '');
    _searchCtr = TextEditingController();
    _selectedMids = (widget.editingGroup?.mids ?? const <int>[]).toSet();
    _loadFollowings();
  }

  @override
  void dispose() {
    _nameCtr.dispose();
    _searchCtr.dispose();
    super.dispose();
  }

  Future<void> _loadFollowings({bool forceRefresh = false}) async {
    setState(() {
      _followingsState = LoadingState.loading();
    });
    final res = await widget.controller.loadFollowingsForPicker(
      forceRefresh: forceRefresh,
    );
    if (!mounted) return;
    setState(() {
      _followingsState = res;
    });
  }

  Future<void> _onSave() async {
    final name = _nameCtr.text.trim();
    if (name.isEmpty) {
      SmartDialog.showToast('请输入分组名称');
      return;
    }
    if (_selectedMids.isEmpty) {
      SmartDialog.showToast('请至少选择一位 UP 主');
      return;
    }
    final mids = _selectedMids.toList();
    Get.back();
    if (_isEditing) {
      await widget.controller.updateLocalGroup(
        widget.editingGroup!.localId!,
        name,
        mids,
      );
      SmartDialog.showToast('已更新分组');
    } else {
      await widget.controller.createLocalGroup(name, mids);
      SmartDialog.showToast('已创建分组');
    }
  }

  void _onDelete() {
    final group = widget.editingGroup;
    if (group?.localId == null) return;
    showConfirmDialog(
      context: context,
      title: const Text('删除分组'),
      content: Text('确定删除本地分组「${group!.name}」吗？（不会影响你的 B 站关注）'),
      onConfirm: () async {
        Get.back();
        await widget.controller.deleteLocalGroup(group.localId!);
        SmartDialog.showToast('已删除分组');
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(_isEditing ? '编辑本地分组' : '新建本地分组'),
      contentPadding: const .fromLTRB(20, 12, 20, 0),
      content: SizedBox(
        width: 360,
        height: 440,
        child: Column(
          children: [
            TextField(
              controller: _nameCtr,
              maxLength: 20,
              decoration: const InputDecoration(
                labelText: '分组名称',
                hintText: '例如：学习、摸鱼、动画区',
                isDense: true,
                border: OutlineInputBorder(),
                counterText: '',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _searchCtr,
              onChanged: (v) => setState(() => _keyword = v.trim().toLowerCase()),
              decoration: InputDecoration(
                hintText: '搜索已关注的 UP 主',
                prefixIcon: const Icon(Icons.search, size: 18),
                isDense: true,
                border: const OutlineInputBorder(),
                suffixIcon: _keyword.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 18),
                        onPressed: () {
                          _searchCtr.clear();
                          setState(() => _keyword = '');
                        },
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Text(
                  '已选 ${_selectedMids.length} 位 UP 主',
                  style: TextStyle(
                    fontSize: 12,
                    color: colorScheme.outline,
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () => _loadFollowings(forceRefresh: true),
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('刷新关注', style: TextStyle(fontSize: 12)),
                  style: TextButton.styleFrom(visualDensity: .compact),
                ),
              ],
            ),
            Expanded(child: _buildFollowList(colorScheme)),
          ],
        ),
      ),
      actions: [
        if (_isEditing)
          TextButton(
            onPressed: _onDelete,
            child: Text(
              '删除',
              style: TextStyle(color: colorScheme.error),
            ),
          ),
        TextButton(
          onPressed: Get.back,
          child: Text(
            '取消',
            style: TextStyle(color: colorScheme.outline),
          ),
        ),
        FilledButton(
          onPressed: _onSave,
          child: const Text('保存'),
        ),
      ],
    );
  }

  Widget _buildFollowList(ColorScheme colorScheme) {
    return switch (_followingsState) {
      Loading() => const Center(child: CircularProgressIndicator()),
      Error(:final errMsg) => Center(
        child: Column(
          mainAxisSize: .min,
          children: [
            Text(
              errMsg ?? '加载关注列表失败',
              textAlign: .center,
              style: TextStyle(color: colorScheme.outline),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => _loadFollowings(forceRefresh: true),
              child: const Text('重试'),
            ),
          ],
        ),
      ),
      Success(:final response) => () {
        final filtered = _keyword.isEmpty
            ? response
            : response
                  .where(
                    (e) => (e.uname ?? '').toLowerCase().contains(_keyword),
                  )
                  .toList();
        if (filtered.isEmpty) {
          return Center(
            child: Text(
              _keyword.isEmpty ? '暂无关注 UP 主' : '未找到匹配的 UP 主',
              style: TextStyle(color: colorScheme.outline),
            ),
          );
        }
        return ListView.builder(
          itemCount: filtered.length,
          itemBuilder: (context, index) {
            final item = filtered[index];
            final checked = _selectedMids.contains(item.mid);
            return CheckboxListTile(
              value: checked,
              dense: true,
              contentPadding: .zero,
              controlAffinity: .trailing,
              secondary: NetworkImgLayer(
                src: item.face,
                width: 32,
                height: 32,
                type: .avatar,
              ),
              title: Text(
                item.uname ?? item.mid.toString(),
                maxLines: 1,
                overflow: .ellipsis,
                style: const TextStyle(fontSize: 13.5),
              ),
              onChanged: (val) {
                setState(() {
                  if (val == true) {
                    _selectedMids.add(item.mid);
                  } else {
                    _selectedMids.remove(item.mid);
                  }
                });
              },
            );
          },
        );
      }(),
    };
  }
}
