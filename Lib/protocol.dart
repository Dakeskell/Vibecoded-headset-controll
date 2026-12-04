/// Protocolo Jieli RCSP sobre BLE para los auriculares QCY H3 (BH23H3A).
///
/// Dart puro, sin dependencias: se puede probar sin Bluetooth.
///
/// Trama de comando:  FE DC BA | flag | opCode | len(2B BE) | sn | params | EF
/// Trama de respuesta: FE DC BA | 00   | opCode | len(2B BE) | status | sn | datos | EF
/// `len` cuenta todo lo que hay entre el campo len y el EF final.
///
/// SEGURIDAD: este archivo solo construye comandos de una lista cerrada
/// (handshake, lecturas, ANC, preset de EQ, modo juego). NO hay ninguna función
/// para reset, reinicio, desemparejar ni actualizar firmware, y no debe añadirse.
library;

/// Servicio GATT de control del H3 (Jieli RCSP).
const String rcspServiceUuid = '0000a002-0000-1000-8000-00805f9b34fb';

/// Característica de escritura (write without response).
const String rcspWriteUuid = '00000001-0000-1000-8000-00805f9b34fb';

/// Característica de notificaciones.
const String rcspNotifyUuid = '00000002-0000-1000-8000-00805f9b34fb';

const int opNotifyCommunicationWay = 0x0B;
const int opCustom = 0xFF; // túnel de comandos TLV de QCY
const int opAdvSet = 0xC0;
const int opAdvGet = 0xC1;

const int flagCommand = 0xC0; // comando que espera respuesta
const int flagResponse = 0x00; // respuesta

/// Construye una trama RCSP de comando.
List<int> buildFrame({
  required int flag,
  required int opCode,
  required int sn,
  List<int> params = const [],
}) {
  final len = 1 + params.length; // sn + params
  return <int>[
    0xFE,
    0xDC,
    0xBA,
    flag & 0xFF,
    opCode & 0xFF,
    (len >> 8) & 0xFF,
    len & 0xFF,
    sn & 0xFF,
    ...params,
    0xEF,
  ];
}

/// Handshake obligatorio al conectar (NOTIFY_COMMUNICATION_WAY).
List<int> buildHandshake(int sn) =>
    buildFrame(flag: flagCommand, opCode: opNotifyCommunicationWay, sn: sn, params: const [0x00, 0x00]);

/// Lectura de uno o varios comandos TLV de QCY: FE <n> <ids...>.
List<int> buildReadTlv(int sn, List<int> ids) => buildFrame(
      flag: flagCommand,
      opCode: opCustom,
      sn: sn,
      params: <int>[0xFE, ids.length, ...ids],
    );

/// Escritura de un TLV de QCY dentro del túnel 0xFF.
List<int> buildWriteTlv(int sn, int cmd, List<int> data) => buildFrame(
      flag: flagCommand,
      opCode: opCustom,
      sn: sn,
      params: <int>[cmd, data.length, ...data],
    );

/// Lectura de atributos ADV (batería = bit 0, nombre = bit 1, modo juego = bit 5).
List<int> buildAdvGet(int sn, int mask) => buildFrame(
      flag: flagCommand,
      opCode: opAdvGet,
      sn: sn,
      params: <int>[(mask >> 24) & 0xFF, (mask >> 16) & 0xFF, (mask >> 8) & 0xFF, mask & 0xFF],
    );

const int advMaskBattery = 0x00000001;
const int advMaskGameMode = 0x00000020;

/// Modo juego (baja latencia): 02 = activado, 01 = desactivado.
List<int> buildGameMode(int sn, bool on) => buildFrame(
      flag: flagCommand,
      opCode: opAdvSet,
      sn: sn,
      params: <int>[0x02, 0x05, on ? 0x02 : 0x01],
    );

// ---------------------------------------------------------------------------
// Cancelación de ruido (TLV 0x17 con datos [modo, escena, nivel])
// ---------------------------------------------------------------------------

enum AncMode { off, indoor, commuting, noisy, antiWind, adaptive, transparency }

extension AncModeInfo on AncMode {
  String get label => switch (this) {
        AncMode.off => 'Apagado',
        AncMode.indoor => 'Interior',
        AncMode.commuting => 'Transporte',
        AncMode.noisy => 'Ruidoso',
        AncMode.antiWind => 'Anti-viento',
        AncMode.adaptive => 'Adaptativo',
        AncMode.transparency => 'Transparencia',
      };

  /// Nivel máximo seleccionable (0-based).
  int get maxLevel => switch (this) {
        AncMode.indoor || AncMode.commuting || AncMode.noisy => 2,
        AncMode.transparency => 6,
        _ => 0,
      };

  int get defaultLevel => switch (this) {
        AncMode.indoor || AncMode.commuting || AncMode.noisy => 2,
        AncMode.transparency => 4,
        _ => 0,
      };
}

int _clampInt(int v, int lo, int hi) => v < lo ? lo : (v > hi ? hi : v);

/// Devuelve los tres bytes [modo, escena, nivel] para un modo ANC.
List<int> ancBytes(AncMode mode, int level) {
  final lv = _clampInt(level, 0, mode.maxLevel);
  switch (mode) {
    case AncMode.off:
      return [2, 0, 0];
    case AncMode.indoor:
      return [1, 1, lv];
    case AncMode.commuting:
      return [1, 2, lv];
    case AncMode.noisy:
      return [1, 3, lv];
    case AncMode.antiWind:
      return [1, 4, 0];
    case AncMode.adaptive:
      return [1, 5, 0];
    case AncMode.transparency:
      // La app oficial convierte (3,1,0) en (3,2,0).
      return lv == 0 ? [3, 2, 0] : [3, 1, lv];
  }
}

List<int> buildAnc(int sn, AncMode mode, int level) =>
    buildWriteTlv(sn, 0x17, ancBytes(mode, level));

class AncState {
  const AncState(this.mode, this.level);
  final AncMode mode;
  final int level;
}

/// Interpreta [modo, escena, nivel]. Devuelve null si no se reconoce.
AncState? decodeAnc(int mode, int scene, int level) {
  switch (mode) {
    case 2:
      return const AncState(AncMode.off, 0);
    case 3:
      return AncState(AncMode.transparency, _clampInt(level, 0, 6));
    case 1:
      switch (scene) {
        case 1:
          return AncState(AncMode.indoor, _clampInt(level, 0, 2));
        case 2:
          return AncState(AncMode.commuting, _clampInt(level, 0, 2));
        case 3:
          return AncState(AncMode.noisy, _clampInt(level, 0, 2));
        case 4:
          return const AncState(AncMode.antiWind, 0);
        case 5:
          return const AncState(AncMode.adaptive, 0);
      }
  }
  return null;
}

/// Busca el patrón `17 03 a b c` en los datos de una respuesta del túnel 0xFF.
List<int>? findAncBytes(List<int> data) {
  for (var i = 0; i + 4 < data.length; i++) {
    if (data[i] == 0x17 && data[i + 1] == 0x03) {
      return [data[i + 2], data[i + 3], data[i + 4]];
    }
  }
  return null;
}

// ---------------------------------------------------------------------------
// Ecualizador: selección de preset de fábrica (TLV 0x22, datos [id, 0, 0])
// ---------------------------------------------------------------------------

/// Presets de fábrica del H3 (ids tomados de proyectos que documentan el H3).
const Map<int, String> eqPresets = {
  1: 'Por defecto',
  2: 'Pop',
  3: 'Bajos potentes',
  4: 'Rock',
  5: 'Suave',
  6: 'Clásica',
};

List<int> buildEqPreset(int sn, int presetId) => buildWriteTlv(sn, 0x22, [presetId, 0x00, 0x00]);

// ---------------------------------------------------------------------------
// Lectura de tramas entrantes
// ---------------------------------------------------------------------------

class RcspFrame {
  const RcspFrame({required this.flag, required this.opCode, required this.params});
  final int flag;
  final int opCode;
  final List<int> params;

  bool get isResponse => flag == flagResponse;
}

/// Reensambla tramas RCSP a partir de notificaciones BLE fragmentadas.
class RcspParser {
  final List<int> _buf = <int>[];

  List<RcspFrame> feed(List<int> data) {
    _buf.addAll(data);
    final out = <RcspFrame>[];
    while (true) {
      var start = -1;
      for (var i = 0; i + 2 < _buf.length; i++) {
        if (_buf[i] == 0xFE && _buf[i + 1] == 0xDC && _buf[i + 2] == 0xBA) {
          start = i;
          break;
        }
      }
      if (start < 0) {
        if (_buf.length > 2) _buf.removeRange(0, _buf.length - 2);
        break;
      }
      if (start > 0) _buf.removeRange(0, start);
      if (_buf.length < 7) break;
      final plen = (_buf[5] << 8) | _buf[6];
      if (plen > 2048) {
        _buf.removeAt(0);
        continue;
      }
      final total = 7 + plen + 1;
      if (_buf.length < total) break;
      if (_buf[total - 1] != 0xEF) {
        _buf.removeAt(0);
        continue;
      }
      out.add(RcspFrame(
        flag: _buf[3],
        opCode: _buf[4],
        params: List<int>.from(_buf.sublist(7, 7 + plen)),
      ));
      _buf.removeRange(0, total);
    }
    return out;
  }

  void clear() => _buf.clear();
}

/// ACK para un push del auricular que llega con flag 0xC0.
List<int> buildAck(int opCode, int sn) =>
    <int>[0xFE, 0xDC, 0xBA, 0x00, opCode & 0xFF, 0x00, 0x02, 0x00, sn & 0xFF, 0xEF];

// ---------------------------------------------------------------------------
// Atributos ADV (respuesta a 0xC1): lista de [len][tipo][valor...]
// ---------------------------------------------------------------------------

Map<int, List<int>> parseAdvAttrs(List<int> data) {
  final out = <int, List<int>>{};
  var i = 0;
  while (i + 1 < data.length) {
    final len = data[i];
    if (len < 1 || i + 1 + len > data.length) break;
    final type = data[i + 1];
    out[type] = List<int>.from(data.sublist(i + 2, i + 1 + len));
    i += 1 + len;
  }
  return out;
}

/// Batería (%) a partir del valor del atributo 0. Mejor esfuerzo: usa el
/// primer byte con porcentaje válido (el bit 7 indica carga).
({int percent, bool charging})? decodeBattery(List<int> value) {
  for (final b in value) {
    final pct = b & 0x7F;
    if (pct >= 0 && pct <= 100) {
      return (percent: pct, charging: (b & 0x80) != 0);
    }
  }
  return null;
}

String hex(List<int> bytes) =>
    bytes.map((b) => (b & 0xFF).toRadixString(16).padLeft(2, '0').toUpperCase()).join(' ');
