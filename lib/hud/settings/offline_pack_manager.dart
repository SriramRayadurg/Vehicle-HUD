import 'package:flutter/material.dart';

/// ---------------------------------------------------------------------------
/// Batch 3 — Wi-Fi-only Offline Region/Pack Manager (spec: radio discipline).
///
/// Packs = vector map region + hazard geohash bundle + highway POI index,
/// prefetched BEFORE departure over Wi-Fi only. The model/manager here are
/// storage-agnostic; the actual download transport is a platform concern
/// (Batch 4: scoped storage / Documents, Wi-Fi-only connectivity check).
/// UI shows size, last-updated timestamp and one-tap deletion, per spec.
/// ---------------------------------------------------------------------------

enum PackKind { mapVector, hazardBundle, poiIndex }

class OfflinePack {
  const OfflinePack({
    required this.id,
    required this.name,
    required this.kind,
    required this.sizeBytes,
    required this.updatedAt,
    this.installed = true,
  });

  final String id;
  final String name;
  final PackKind kind;
  final int sizeBytes;
  final DateTime updatedAt;

  /// false => available for download but not yet on device.
  final bool installed;

  OfflinePack copyWith({bool? installed, DateTime? updatedAt}) => OfflinePack(
        id: id,
        name: name,
        kind: kind,
        sizeBytes: sizeBytes,
        updatedAt: updatedAt ?? this.updatedAt,
        installed: installed ?? this.installed,
      );

  String get sizeLabel {
    if (sizeBytes >= 1024 * 1024 * 1024) {
      return '${(sizeBytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    }
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(0)} MB';
  }
}

/// Storage-agnostic manager. [fetcher] simulates/plugs the Wi-Fi-only
/// download; deletion is synchronous metadata + store removal.
class OfflinePackManager {
  OfflinePackManager({List<OfflinePack>? initial, this.fetcher})
      : _packs = <String, OfflinePack>{
          for (final OfflinePack p in initial ?? const <OfflinePack>[]) p.id: p,
        };

  final Future<OfflinePack?> Function(OfflinePack pack)? fetcher;
  final Map<String, OfflinePack> _packs;

  List<OfflinePack> get packs {
    final List<OfflinePack> list = _packs.values.toList()
      ..sort((OfflinePack a, OfflinePack b) =>
          a.kind.index != b.kind.index
              ? a.kind.index.compareTo(b.kind.index)
              : a.name.compareTo(b.name),);
    return list;
  }

  /// Wi-Fi-only download. Returns false when no fetcher is configured or the
  /// fetch fails; callers surface a toast — never retry silently (radio
  /// discipline).
  Future<bool> download(OfflinePack pack) async {
    if (fetcher == null) return false;
    final OfflinePack? result = await fetcher!(pack);
    if (result == null) return false;
    _packs[pack.id] = result.copyWith(installed: true, updatedAt: DateTime.now());
    return true;
  }

  /// One-tap deletion: frees the pack immediately.
  void delete(String id) => _packs.remove(id);

  int get installedBytes => _packs.values
      .where((OfflinePack p) => p.installed)
      .fold(0, (int s, OfflinePack p) => s + p.sizeBytes);
}

/// Pack manager screen (opened from Settings; Wi-Fi-only note included).
class PackManagerView extends StatelessWidget {
  const PackManagerView({super.key, required this.manager, this.onDeleted});

  final OfflinePackManager manager;
  final VoidCallback? onDeleted;

  @override
  Widget build(BuildContext context) {
    final List<OfflinePack> packs = manager.packs;
    return ColoredBox(
      color: const Color(0xFF000000),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(
                'OFFLINE PACKS',
                style: TextStyle(
                  color: Color(0xFFE0E0E0),
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.4,
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                'Download over Wi-Fi only, before departure. Zero per-fix '
                'network calls while driving.',
                style: TextStyle(color: Color(0xFF757575), fontSize: 11, height: 1.4),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.separated(
                itemCount: packs.length,
                separatorBuilder: (_, __) =>
                    const Divider(color: Color(0xFF1C222C), height: 1),
                itemBuilder: (BuildContext context, int i) {
                  final OfflinePack p = packs[i];
                  return ListTile(
                    dense: true,
                    title: Text(
                      p.name,
                      style: const TextStyle(
                        color: Color(0xFFE0E0E0),
                        fontSize: 13,
                        letterSpacing: 0.6,
                      ),
                    ),
                    subtitle: Text(
                      '${p.kind.name} · ${p.sizeLabel} · '
                      '${p.installed ? _date(p.updatedAt) : 'not downloaded'}',
                      style: const TextStyle(color: Color(0xFF757575), fontSize: 11),
                    ),
                    trailing: p.installed
                        ? IconButton(
                            icon: const Icon(Icons.delete_outline,
                                color: Color(0xFFEF5350), size: 20,),
                            tooltip: 'Delete pack',
                            onPressed: () {
                              manager.delete(p.id);
                              onDeleted?.call();
                            },
                          )
                        : TextButton(
                            onPressed: () => manager.download(p),
                            child: const Text(
                              'GET',
                              style: TextStyle(
                                color: Color(0xFF4FC3F7),
                                fontSize: 12,
                                letterSpacing: 1.2,
                              ),
                            ),
                          ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                'Installed: ${manager.packs.where((OfflinePack p) => p.installed).length} '
                'packs · ${_bytes(manager.installedBytes)}',
                style: const TextStyle(color: Color(0xFF616161), fontSize: 11),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _date(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static String _bytes(int b) {
    if (b >= 1024 * 1024 * 1024) {
      return '${(b / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    }
    return '${(b / (1024 * 1024)).toStringAsFixed(0)} MB';
  }
}
