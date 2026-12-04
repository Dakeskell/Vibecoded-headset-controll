import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'protocol.dart';

class FoundDevice {
  const FoundDevice({
    required this.device,
    required this.id,
    required this.name,
    required this.rssi,
    required this.hasRcsp,
  });

  final BluetoothDevice device;
  final String id;
  final String name;
  final int rssi;

  /// true si anuncia el servicio RCSP A002 (o ya está conectado al sistema con él).
  final bool hasRcsp;

  bool get looksLikeQcy {
    final n = name.toLowerCase();
    return hasRcsp || n.contains('qcy') || n.contains('h3');
  }
}

class H3Controller extends ChangeNotifier {
  final List<FoundDevice> found = <FoundDevice>[];
  bool showAll = false;
  bool scanning = false;
  bool connecting = false;
  bool connected = false;
  String? error;
  String deviceName = '';

  AncMode? anc;
  int ancLevel = 0;
  bool ancBusy = false;
  List<int>? ancRaw;

  int? battery;
  bool charging = false;
  bool? gameMode;
  int? eqPreset;

  final List<String> logLines = <String>[];

  BluetoothDevice? _device;
  BluetoothCharacteristic? _write;
  BluetoothCharacteristic? _notify;
  StreamSubscription<List<ScanResult>>? _scanSub;
  StreamSubscription<bool>? _isScanningSub;
  StreamSubscription<BluetoothConnectionState>? _connSub;
  StreamSubscription<List<int>>? _notifySub;
  Timer? _poll;
  final RcspParser _parser = RcspParser();
  int _sn = 0;

  List<FoundDevice> get visible =>
      showAll ? List<FoundDevice>.unmodifiable(found) : found.where((d) => d.looksLikeQcy).toList();

  String get logText => logLines.join('\n');

  void _log(String line) {
    final t = DateTime.now();
    final ts =
        '${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';
    logLines.add('[$ts] $line');
    if (logLines.length > 400) logLines.removeRange(0, logLines.length - 400);
    if (kDebugMode) debugPrint(line);
    notifyListeners();
  }

  void setError(String message) {
    error = message;
    notifyListeners();
  }

  void toggleShowAll(bool v) {
    showAll = v;
    notifyListeners();
  }

  int _nextSn() {
    _sn = (_sn + 1) & 0xFF;
    if (_sn == 0) _sn = 1;
    return _sn;
  }

  // -------------------------------------------------------------------------
  // Escaneo
  // -------------------------------------------------------------------------

  Future<void> _ensureAdapterOn() async {
    if (await FlutterBluePlus.isSupported == false) {
      throw StateError('Este teléfono no tiene Bluetooth LE');
    }
    if (FlutterBluePlus.adapterStateNow != BluetoothAdapterState.on) {
      await FlutterBluePlus.turnOn();
      await FlutterBluePlus.adapterState
          .where((s) => s == BluetoothAdapterState.on)
          .first
          .timeout(const Duration(seconds: 8));
    }
  }

  Future<void> startScan() async {
    error = null;
    try {
      await _ensureAdapterOn();
    } catch (e) {
      error = 'Bluetooth: $e';
      notifyListeners();
      return;
    }
    found.clear();
    notifyListeners();

    await _isScanningSub?.cancel();
    _isScanningSub = FlutterBluePlus.isScanning.listen((s) {
      scanning = s;
      notifyListeners();
    });
    await _scanSub?.cancel();
    _scanSub = FlutterBluePlus.onScanResults.listen(_onScanResults);

    // Dispositivos ya conectados al sistema que exponen el servicio RCSP.
    try {
      final system = await FlutterBluePlus.systemDevices([Guid(rcspServiceUuid)]);
      for (final d in system) {
        _upsert(FoundDevice(
          device: d,
          id: d.remoteId.str,
          name: d.platformName,
          rssi: 0,
          hasRcsp: true,
        ));
      }
    } catch (e) {
      _log('systemDevices: $e');
    }

    try {
      await FlutterBluePlus.startScan(
        timeout: const Duration(seconds: 12),
        androidUsesFineLocation: false,
      );
    } catch (e) {
      error = 'No se pudo escanear: $e';
      notifyListeners();
    }
  }

  Future<void> stopScan() async {
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
  }

  void _upsert(FoundDevice d) {
    final i = found.indexWhere((x) => x.id == d.id);
    if (i >= 0) {
      final old = found[i];
      found[i] = FoundDevice(
        device: d.device,
        id: d.id,
        name: d.name.isNotEmpty ? d.name : old.name,
        rssi: d.rssi != 0 ? d.rssi : old.rssi,
        hasRcsp: d.hasRcsp || old.hasRcsp,
      );
    } else {
      found.add(d);
    }
    notifyListeners();
  }

  void _onScanResults(List<ScanResult> results) {
    for (final r in results) {
      final adv = r.advertisementData;
      final name = adv.advName.isNotEmpty ? adv.advName : r.device.platformName;
      final hasRcsp = adv.serviceUuids.any((g) => g.str128.toLowerCase().contains('0000a002'));
      _upsert(FoundDevice(
        device: r.device,
        id: r.device.remoteId.str,
        name: name,
        rssi: r.rssi,
        hasRcsp: hasRcsp,
      ));
    }
  }

  // -------------------------------------------------------------------------
  // Conexión
  // -------------------------------------------------------------------------

  Future<void> connect(FoundDevice f) async {
    if (connecting) return;
    await stopScan();
    await _teardown();
    connecting = true;
    error = null;
    deviceName = f.name.isNotEmpty ? f.name : f.id;
    notifyListeners();

    try {
      final d = f.device;
      _log('Conectando a ${f.id} (${f.name})');
      await d.connect(timeout: const Duration(seconds: 25));
      _device = d;

      final services = await d.discoverServices(timeout: 20);
      BluetoothService? svc;
      for (final s in services) {
        if (s.uuid.str128.toLowerCase().contains('0000a002')) svc = s;
      }
      if (svc == null) {
        final list = services.map((s) => s.uuid.str128).join(', ');
        throw StateError('No encontré el servicio RCSP A002. Servicios: ${list.isEmpty ? "(ninguno)" : list}');
      }
      for (final c in svc.characteristics) {
        final u = c.uuid.str128.toLowerCase();
        if (u.startsWith('00000001-')) _write = c;
        if (u.startsWith('00000002-')) _notify = c;
      }
      if (_write == null || _notify == null) {
        throw StateError('Faltan las características 0001/0002 del servicio A002');
      }

      _parser.clear();
      await _notify!.setNotifyValue(true);
      _notifySub = _notify!.lastValueStream.listen(_onData);
      _connSub = d.connectionState.listen((s) {
        if (s == BluetoothConnectionState.disconnected && connected) {
          _log('Desconectado');
          _onLost();
        }
      });

      connected = true;
      connecting = false;
      notifyListeners();

      // Handshake obligatorio y lecturas iniciales.
      await _send(buildHandshake(_nextSn()));
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await refresh();
      _poll = Timer.periodic(const Duration(seconds: 10), (_) => refresh());
    } catch (e) {
      _log('ERROR al conectar: $e');
      error = e.toString();
      connecting = false;
      connected = false;
      await _teardown();
      notifyListeners();
    }
  }

  void _onLost() {
    connected = false;
    _poll?.cancel();
    _poll = null;
    notifyListeners();
  }

  Future<void> disconnect() async {
    await _teardown();
    connected = false;
    connecting = false;
    notifyListeners();
  }

  Future<void> _teardown() async {
    _poll?.cancel();
    _poll = null;
    await _notifySub?.cancel();
    await _connSub?.cancel();
    _notifySub = null;
    _connSub = null;
    _write = null;
    _notify = null;
    if (_device != null) {
      try {
        await _device!.disconnect();
      } catch (_) {}
    }
    _device = null;
    battery = null;
    anc = null;
    gameMode = null;
    eqPreset = null;
    ancBusy = false;
  }

  // -------------------------------------------------------------------------
  // Envío
  // -------------------------------------------------------------------------

  Future<void> _send(List<int> frame) async {
    final c = _write;
    if (c == null) throw StateError('No hay conexión');
    _log('TX ${hex(frame)}');
    final withoutResponse = c.properties.writeWithoutResponse;
    const chunk = 20;
    for (var i = 0; i < frame.length; i += chunk) {
      final end = (i + chunk < frame.length) ? i + chunk : frame.length;
      await c.write(frame.sublist(i, end), withoutResponse: withoutResponse);
      if (end < frame.length) {
        await Future<void>.delayed(const Duration(milliseconds: 15));
      }
    }
  }

  Future<void> _safe(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      _log('ERROR: $e');
      error = e.toString();
      notifyListeners();
    }
  }

  /// Lee batería, ANC, modo juego y EQ.
  Future<void> refresh() async {
    if (!connected) return;
    await _safe(() async {
      await _send(buildAdvGet(_nextSn(), advMaskBattery));
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await _send(buildReadTlv(_nextSn(), [0x17]));
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await _send(buildAdvGet(_nextSn(), advMaskGameMode));
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await _send(buildReadTlv(_nextSn(), [0x22]));
    });
  }

  Future<void> setAnc(AncMode mode, {int? level}) async {
    if (!connected || ancBusy) return;
    final lv = level ?? (mode == anc ? ancLevel : mode.defaultLevel);
    ancBusy = true;
    anc = mode;
    ancLevel = lv > mode.maxLevel ? mode.maxLevel : (lv < 0 ? 0 : lv);
    notifyListeners();
    await _safe(() => _send(buildAnc(_nextSn(), mode, ancLevel)));
    // La app oficial deja ~1,5 s entre cambios; el auricular puede ignorar los más rápidos.
    Timer(const Duration(milliseconds: 1600), () {
      ancBusy = false;
      notifyListeners();
    });
    Timer(const Duration(milliseconds: 900), () {
      if (connected) {
        _safe(() => _send(buildReadTlv(_nextSn(), [0x17])));
      }
    });
  }

  Future<void> setEqPreset(int id) async {
    if (!connected) return;
    eqPreset = id;
    notifyListeners();
    await _safe(() => _send(buildEqPreset(_nextSn(), id)));
    Timer(const Duration(milliseconds: 700), () {
      if (connected) {
        _safe(() => _send(buildReadTlv(_nextSn(), [0x22])));
      }
    });
  }

  Future<void> setGameMode(bool on) async {
    if (!connected) return;
    gameMode = on;
    notifyListeners();
    await _safe(() => _send(buildGameMode(_nextSn(), on)));
    Timer(const Duration(milliseconds: 700), () {
      if (connected) {
        _safe(() => _send(buildAdvGet(_nextSn(), advMaskGameMode)));
      }
    });
  }

  // -------------------------------------------------------------------------
  // Recepción
  // -------------------------------------------------------------------------

  void _onData(List<int> data) {
    if (data.isEmpty) return;
    _log('RX ${hex(data)}');
    for (final f in _parser.feed(data)) {
      _handleFrame(f);
    }
  }

  void _handleFrame(RcspFrame f) {
    List<int> payload;
    if (f.isResponse) {
      // [status][sn][datos...]
      if (f.params.length < 2) return;
      final status = f.params[0];
      if (status != 0) _log('Aviso: respuesta con status $status (op ${f.opCode.toRadixString(16)})');
      payload = f.params.sublist(2);
    } else {
      // Push del auricular: [sn][datos...]; con flag C0 hay que confirmar.
      if (f.params.isEmpty) return;
      final sn = f.params[0];
      payload = f.params.sublist(1);
      if ((f.flag & 0x40) != 0) {
        final ack = buildAck(f.opCode, sn);
        _log('TX ACK ${hex(ack)}');
        _safe(() async {
          final c = _write;
          if (c != null) {
            await c.write(ack, withoutResponse: c.properties.writeWithoutResponse);
          }
        });
      }
    }
    _interpret(f.opCode, payload);
  }

  void _interpret(int op, List<int> data) {
    if (op == opCustom) {
      final a = findAncBytes(data);
      if (a != null) {
        ancRaw = a;
        final s = decodeAnc(a[0], a[1], a[2]);
        if (s != null) {
          if (!ancBusy) {
            anc = s.mode;
            ancLevel = s.level;
          }
        } else {
          _log('Estado ANC desconocido: ${hex(a)}');
        }
      } else {
        // Preset de EQ: patrón 22 <len> <id> ...
        for (var i = 0; i + 2 < data.length; i++) {
          if (data[i] == 0x22 && data[i + 1] >= 1) {
            final id = data[i + 2];
            if (eqPresets.containsKey(id)) {
              eqPreset = id;
            }
            break;
          }
        }
      }
      notifyListeners();
    } else if (op == opAdvGet || op == opAdvSet) {
      final attrs = parseAdvAttrs(data);
      final b = attrs[0x00];
      if (b != null) {
        final dec = decodeBattery(b);
        if (dec != null) {
          battery = dec.percent;
          charging = dec.charging;
        }
      }
      final g = attrs[0x05];
      if (g != null && g.isNotEmpty) {
        gameMode = g[0] == 0x02;
      }
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _scanSub?.cancel();
    _isScanningSub?.cancel();
    _teardown();
    super.dispose();
  }
}
