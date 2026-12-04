import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'controller.dart';
import 'protocol.dart';

void main() => runApp(const H3App());

class H3App extends StatelessWidget {
  const H3App({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'H3 Control',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF7C4DFF)),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF7C4DFF),
          brightness: Brightness.dark,
        ),
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final H3Controller _c = H3Controller();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scan());
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    if (Platform.isAndroid) {
      final st = await [Permission.bluetoothScan, Permission.bluetoothConnect].request();
      final denied = st.values.any((s) => !s.isGranted);
      if (denied) {
        _c.setError('Faltan los permisos de Bluetooth. Concédelos en los ajustes de la app.');
        return;
      }
    }
    await _c.startScan();
  }

  void _showLog() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.8,
        maxChildSize: 0.95,
        builder: (ctx, scroll) => ListenableBuilder(
          listenable: _c,
          builder: (ctx, _) => Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text('Registro', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                    ),
                    TextButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _c.logText));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Registro copiado')),
                        );
                      },
                      icon: const Icon(Icons.copy),
                      label: const Text('Copiar'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  controller: scroll,
                  padding: const EdgeInsets.all(16),
                  child: SelectableText(
                    _c.logLines.isEmpty ? '(vacío)' : _c.logText,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(
            title: const Text('H3 Control'),
            actions: [
              IconButton(
                tooltip: 'Registro',
                onPressed: _showLog,
                icon: const Icon(Icons.receipt_long_outlined),
              ),
              if (_c.connected)
                IconButton(
                  tooltip: 'Desconectar',
                  onPressed: _c.disconnect,
                  icon: const Icon(Icons.link_off),
                )
              else
                IconButton(
                  tooltip: 'Buscar de nuevo',
                  onPressed: (_c.scanning || _c.connecting) ? null : _scan,
                  icon: const Icon(Icons.refresh),
                ),
            ],
          ),
          body: _c.connected ? _ControlView(c: _c) : _ScanView(c: _c),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Pantalla de búsqueda
// ---------------------------------------------------------------------------

class _ScanView extends StatelessWidget {
  const _ScanView({required this.c});
  final H3Controller c;

  String _subtitle(FoundDevice d) {
    final parts = <String>[d.id];
    if (d.rssi != 0) parts.add('${d.rssi} dBm');
    if (d.hasRcsp) parts.add('RCSP');
    return parts.join('  ·  ');
  }

  @override
  Widget build(BuildContext context) {
    final list = c.visible;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Empareja los auriculares en los ajustes de Bluetooth de Android, ciérralos en la app oficial de QCY '
          'y enciéndelos. Solo una app puede controlarlos a la vez.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        if (c.scanning || c.connecting) const LinearProgressIndicator(),
        if (c.error != null)
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(c.error!, style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer)),
            ),
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Mostrar todos los dispositivos BLE'),
          subtitle: const Text('Actívalo si no aparece "QCY H3"'),
          value: c.showAll,
          onChanged: c.toggleShowAll,
        ),
        if (list.isEmpty && !c.scanning)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Text('No encontré auriculares QCY todavía. Toca el botón de actualizar.'),
          ),
        for (final d in list)
          Card(
            child: ListTile(
              leading: Icon(d.hasRcsp ? Icons.headphones : Icons.bluetooth),
              title: Text(d.name.isNotEmpty ? d.name : '(sin nombre)'),
              subtitle: Text(_subtitle(d)),
              trailing: const Icon(Icons.chevron_right),
              onTap: c.connecting ? null : () => c.connect(d),
            ),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Pantalla de control
// ---------------------------------------------------------------------------

class _ControlView extends StatelessWidget {
  const _ControlView({required this.c});
  final H3Controller c;

  static const _ancOrder = <AncMode>[
    AncMode.off,
    AncMode.indoor,
    AncMode.commuting,
    AncMode.noisy,
    AncMode.antiWind,
    AncMode.adaptive,
    AncMode.transparency,
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mode = c.anc;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: ListTile(
            leading: const Icon(Icons.headphones),
            title: Text(c.deviceName.isEmpty ? 'QCY H3' : c.deviceName),
            subtitle: Text(c.battery == null
                ? 'Batería: leyendo…'
                : 'Batería: ${c.battery}%${c.charging ? ' (cargando)' : ''}'),
          ),
        ),
        const SizedBox(height: 8),
        Text('Cancelación de ruido', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final m in _ancOrder)
              ChoiceChip(
                label: Text(m.label),
                selected: mode == m,
                onSelected: c.ancBusy ? null : (_) => c.setAnc(m),
              ),
          ],
        ),
        if (mode != null && mode.maxLevel > 0) ...[
          const SizedBox(height: 12),
          if (mode == AncMode.transparency) ...[
            Text('Nivel de transparencia: ${c.ancLevel}', style: theme.textTheme.bodyMedium),
            Wrap(
              spacing: 6,
              children: [
                for (var i = 0; i <= mode.maxLevel; i++)
                  ChoiceChip(
                    label: Text('$i'),
                    selected: c.ancLevel == i,
                    onSelected: c.ancBusy ? null : (_) => c.setAnc(mode, level: i),
                  ),
              ],
            ),
          ] else ...[
            Text('Intensidad', style: theme.textTheme.bodyMedium),
            const SizedBox(height: 6),
            SegmentedButton<int>(
              segments: [
                for (var i = 0; i <= mode.maxLevel; i++)
                  ButtonSegment<int>(value: i, label: Text('${i + 1}')),
              ],
              selected: {c.ancLevel > mode.maxLevel ? mode.maxLevel : c.ancLevel},
              onSelectionChanged: c.ancBusy ? null : (s) => c.setAnc(mode, level: s.first),
            ),
          ],
        ],
        if (c.ancRaw != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Estado leído del auricular: ${hex(c.ancRaw!)}', style: theme.textTheme.bodySmall),
          ),
        const SizedBox(height: 20),
        Text('Ecualizador (experimental)', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final e in eqPresets.entries)
              ChoiceChip(
                label: Text(e.value),
                selected: c.eqPreset == e.key,
                onSelected: (_) => c.setEqPreset(e.key),
              ),
          ],
        ),
        const SizedBox(height: 12),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Modo juego (baja latencia)'),
          value: c.gameMode ?? false,
          onChanged: (v) => c.setGameMode(v),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: c.refresh,
          icon: const Icon(Icons.sync),
          label: const Text('Actualizar estado'),
        ),
        if (c.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(c.error!, style: TextStyle(color: theme.colorScheme.error)),
          ),
        const SizedBox(height: 16),
        Text(
          'Los cambios se guardan en los auriculares. Si algo no responde, abre el registro (arriba) y copia lo que aparece.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}
