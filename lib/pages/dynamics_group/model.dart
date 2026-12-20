import 'dart:convert';

class DynamicGroupItem {
  const DynamicGroupItem._({
    required this.key,
    required this.name,
    required this.isLocal,
    this.tagid,
    this.count,
    this.localId,
    this.mids = const <int>[],
  });

  factory DynamicGroupItem.bili({
    required int tagid,
    required String name,
    int? count,
  }) => DynamicGroupItem._(
    key: 'bili:$tagid',
    name: name,
    isLocal: false,
    tagid: tagid,
    count: count,
  );

  factory DynamicGroupItem.local({
    required String id,
    required String name,
    required List<int> mids,
  }) => DynamicGroupItem._(
    key: 'local:$id',
    name: name,
    isLocal: true,
    localId: id,
    count: mids.length,
    mids: mids,
  );

  final String key;
  final String name;
  final bool isLocal;
  final int? tagid;
  final int? count;
  final String? localId;
  final List<int> mids;

  Map<String, dynamic> toLocalJson() => {
    'id': localId,
    'name': name,
    'mids': mids,
  };

  static List<DynamicGroupItem> decodeLocalList(String? raw) {
    if (raw == null || raw.isEmpty) return const <DynamicGroupItem>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <DynamicGroupItem>[];
      final result = <DynamicGroupItem>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final id = item['id']?.toString();
        final name = item['name']?.toString().trim();
        if (id == null || id.isEmpty || name == null || name.isEmpty) continue;
        final rawMids = item['mids'];
        final mids = <int>[];
        if (rawMids is List) {
          for (final m in rawMids) {
            if (m is int) {
              mids.add(m);
            } else if (m is String) {
              final parsed = int.tryParse(m);
              if (parsed != null) mids.add(parsed);
            }
          }
        }
        result.add(DynamicGroupItem.local(id: id, name: name, mids: mids));
      }
      return result;
    } catch (_) {
      return const <DynamicGroupItem>[];
    }
  }

  static String encodeLocalList(List<DynamicGroupItem> groups) {
    return jsonEncode(
      groups.where((e) => e.isLocal).map((e) => e.toLocalJson()).toList(),
    );
  }
}
