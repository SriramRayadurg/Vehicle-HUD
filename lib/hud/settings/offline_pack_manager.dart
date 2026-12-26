import 'package:flutter/material.dart';

import '../../core/maps/pmtiles_reader.dart';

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
    this.bounds,
    this.checksumSha256,
    this.path,
  });

  final String id;
  final String name;
  final PackKind kind;
  final int sizeBytes;
  final DateTime updatedAt;

  /// false => available for download but not yet on device.
  final bool installed;

  /// Patch Batch 1 — PMTiles packs carry their region bounds + install-time
  /// sha256 so the manager UI can show coverage and offer one-tap VERIFY.
  final PmtilesBounds? bounds;
  final String? checksumSha256;

  /// Local file path of an installed `.pmtiles` pack (null for non-file
  /// stores); used by the VERIFY action.
  final String? path;

  String get boundsLabel {
    final PmtilesBounds? b = bounds;
    if (b == null) return '';
    return ' · ${b.southLat.toStringAsFixed(2)}–${b.northLat.toStringAsFixed(2)}N '
        '${b.westLon.toStringAsFixed(2)}–${b.eastLon.toStringAsFixed(2)}E';
  }

  OfflinePack copyWith({bool? installed, DateTime? updatedAt}) => OfflinePack(
        id: id,
        name: name,
        kind: kind,
        sizeBytes: sizeBytes,
        updatedAt: updatedAt ?? this.updatedAt,
        installed: installed ?? this.installed,
        bounds: bounds,
        checksumSha256: checksumSha256,
        path: path,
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
  const PackManagerView({
    super.key,
    required this.manager,
    this.onDeleted,
    this.verify,
  });

  final OfflinePackManager manager;
  final VoidCallback? onDeleted;

  /// Patch Batch 1 — one-shot integrity check (sha256 over the local
  /// `.pmtiles` file). Null hides the VERIFY action (non-PMtiles packs).
  final Future<bool> Function(OfflinePack pack)? verify;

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
                      '${p.kind.name} · ${p.sizeLabel}'
                      '${p.boundsLabel} · '
                      '${p.installed ? _date(p.updatedAt) : 'not downloaded'}',
                      style: const TextStyle(color: Color(0xFF757575), fontSize: 11),
                    ),
                    trailing: _PackActions(
                      pack: p,
                      verify: verify,
                      onDownload: () => manager.download(p),
                      onDelete: () {
                        manager.delete(p.id);
                        onDeleted?.call();
                      },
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

/// Row actions: GET (not installed) / VERIFY + DELETE (installed). VERIFY is
/// a one-shot sha256 over the local file; the result shows for the session.
class _PackActions extends StatefulWidget {
  const _PackActions({
    required this.pack,
    required this.onDelete,
    this.verify,
    this.onDownload,
  });

  final OfflinePack pack;
  final VoidCallback onDelete;
  final Future<bool> Function(OfflinePack pack)? verify;
  final Future<void> Function()? onDownload;

  @override
  State<_PackActions> createState() => _PackActionsState();
}

class _PackActionsState extends State<_PackActions> {
  bool _busy = false;
  bool? _verified;

  Future<void> _runVerify() async {
    setState(() => _busy = true);
    final bool ok = await widget.verify!(widget.pack);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _verified = ok;
    });
  }

  @override
  Widget build(BuildContext context) {
    final OfflinePack p = widget.pack;
    if (!p.installed) {
      return TextButton(
        onPressed: widget.onDownload,
        child: const Text(
          'GET',
          style: TextStyle(
            color: Color(0xFF4FC3F7),
            fontSize: 12,
            letterSpacing: 1.2,
          ),
        ),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (widget.verify != null && p.checksumSha256 != null)
          IconButton(
            icon: Icon(
              _verified == null
                  ? Icons.verified_outlined
                  : _verified!
                      ? Icons.verified
                      : Icons.gpp_bad_outlined,
              color: _verified == null
                  ? const Color(0xFF4FC3F7)
                  : _verified!
                      ? const Color(0xFF66BB6A)
                      : const Color(0xFFEF5350),
              size: 20,
            ),
            tooltip: _busy ? 'Verifying…' : 'Verify integrity (sha256)',
            onPressed: _busy ? null : _runVerify,
          ),
        IconButton(
          icon: const Icon(Icons.delete_outline,
              color: Color(0xFFEF5350), size: 20,),
          tooltip: 'Delete pack',
          onPressed: widget.onDelete,
        ),
      ],
    );
  }
}
