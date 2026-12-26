import 'package:flutter/material.dart';

import '../../core/routing/connectivity_mode.dart';
import '../../core/routing/routing_adapter.dart';
import 'connectivity_pill.dart';

/// ---------------------------------------------------------------------------
/// Patch Batch 2 — Routing provider selector (settings sheet).
///
/// Zero mandatory API keys: `offlineReplay` is the default and needs nothing;
/// Valhalla/GraphHopper only need a self-hosted URL (optional); commercial
/// stays an inert stub until a negotiated key exists.
/// ---------------------------------------------------------------------------
class RoutingSettingsSheet extends StatefulWidget {
  const RoutingSettingsSheet({
    super.key,
    required this.provider,
    required this.valhallaUrl,
    required this.graphhopperUrl,
    required this.commercialKey,
    required this.onApply,
    this.connectivity,
    this.onConnectivityChanged,
  });

  final RoutingProviderId provider;
  final String valhallaUrl;
  final String graphhopperUrl;
  final String commercialKey;

  /// Dest-First Batch 1 — connectivity pill (null hides the row; the
  /// Destination Picker header always passes it).
  final ConnectivityMode? connectivity;
  final ValueChanged<ConnectivityMode>? onConnectivityChanged;
  final void Function(
    RoutingProviderId provider, {
    required String valhallaUrl,
    required String graphhopperUrl,
    required String commercialKey,
  }) onApply;

  @override
  State<RoutingSettingsSheet> createState() => _RoutingSettingsSheetState();
}

class _RoutingSettingsSheetState extends State<RoutingSettingsSheet> {
  late RoutingProviderId _provider = widget.provider;
  late final TextEditingController _valhalla =
      TextEditingController(text: widget.valhallaUrl);
  late final TextEditingController _graphhopper =
      TextEditingController(text: widget.graphhopperUrl);
  late final TextEditingController _key =
      TextEditingController(text: widget.commercialKey);

  @override
  void dispose() {
    _valhalla.dispose();
    _graphhopper.dispose();
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (widget.connectivity != null && widget.onConnectivityChanged != null) ...<Widget>[
              const Text(
                'CONNECTIVITY MODE',
                style: TextStyle(
                  color: Color(0xFF78849A),
                  fontSize: 12,
                  letterSpacing: 1.4,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  ConnectivityModePill(
                    mode: widget.connectivity!,
                    onChanged: widget.onConnectivityChanged!,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Auto prefers local packs; Online prefetches the '
                      'corridor once at confirm.',
                      style: TextStyle(color: Color(0xFF5B6577), fontSize: 10),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
            ],
            const Text(
              'ROUTING PROVIDER',
              style: TextStyle(
                color: Color(0xFF78849A),
                fontSize: 12,
                letterSpacing: 1.4,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<RoutingProviderId>(
              value: _provider,
              dropdownColor: const Color(0xFF10141C),
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                filled: true,
                fillColor: Color(0xFF0A0D13),
              ),
              items: RoutingProviderId.values
                  .map(
                    (RoutingProviderId p) => DropdownMenuItem<RoutingProviderId>(
                      value: p,
                      child: Text(
                        switch (p) {
                          RoutingProviderId.offlineReplay =>
                            'Offline replay (default, no network)',
                          RoutingProviderId.valhalla => 'Valhalla (OSM, URL)',
                          RoutingProviderId.graphhopper =>
                            'GraphHopper (OSM, URL)',
                          RoutingProviderId.commercial =>
                            'Commercial (stub, key required)',
                        },
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (RoutingProviderId? p) =>
                  setState(() => _provider = p ?? _provider),
            ),
            const SizedBox(height: 12),
            if (_provider == RoutingProviderId.valhalla)
              TextField(
                controller: _valhalla,
                decoration: const InputDecoration(
                  labelText: 'Valhalla base URL (e.g. https://valhalla.example)',
                  helperText: 'Optional. Empty falls back to offline replay.',
                ),
                style: const TextStyle(fontSize: 13),
              ),
            if (_provider == RoutingProviderId.graphhopper)
              TextField(
                controller: _graphhopper,
                decoration: const InputDecoration(
                  labelText: 'GraphHopper base URL (e.g. https://graph.example)',
                  helperText: 'Optional. Empty falls back to offline replay.',
                ),
                style: const TextStyle(fontSize: 13),
              ),
            if (_provider == RoutingProviderId.commercial)
              TextField(
                controller: _key,
                decoration: const InputDecoration(
                  labelText: 'Commercial API key',
                  helperText:
                      'Stub: without a negotiated key the provider stays inert.',
                ),
                obscureText: true,
                style: const TextStyle(fontSize: 13),
              ),
            const SizedBox(height: 8),
            const Text(
              'Zero mandatory API keys. Online refresh is batched (>=500 m or '
              '>=30 s), never per-fix. Missing speed data hides the badge — '
              'it is never guessed.',
              style: TextStyle(color: Color(0xFF5B6577), fontSize: 11),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () {
                widget.onApply(
                  _provider,
                  valhallaUrl: _valhalla.text,
                  graphhopperUrl: _graphhopper.text,
                  commercialKey: _key.text,
                );
                Navigator.of(context).pop();
              },
              child: const Text('APPLY'),
            ),
          ],
        ),
      ),
    );
  }
}