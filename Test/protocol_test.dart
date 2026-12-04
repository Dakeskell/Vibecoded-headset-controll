import 'package:flutter_test/flutter_test.dart';
import 'package:h3_control/protocol.dart';

List<int> h(String s) =>
    s.split(' ').where((e) => e.isNotEmpty).map((e) => int.parse(e, radix: 16)).toList();

void main() {
  test('lectura de ANC (vector documentado)', () {
    expect(buildReadTlv(1, [0x17]), h('FE DC BA C0 FF 00 04 01 FE 01 17 EF'));
  });

  test('lectura de nombre y de modo juego (ADV_GET)', () {
    expect(buildAdvGet(1, 0x02), h('FE DC BA C0 C1 00 05 01 00 00 00 02 EF'));
    expect(buildAdvGet(1, advMaskGameMode), h('FE DC BA C0 C1 00 05 01 00 00 00 20 EF'));
    expect(buildAdvGet(1, advMaskBattery), h('FE DC BA C0 C1 00 05 01 00 00 00 01 EF'));
  });

  test('modo juego activado', () {
    expect(buildGameMode(1, true), h('FE DC BA C0 C0 00 04 01 02 05 02 EF'));
    expect(buildGameMode(1, false), h('FE DC BA C0 C0 00 04 01 02 05 01 EF'));
  });

  test('handshake', () {
    expect(buildHandshake(1), h('FE DC BA C0 0B 00 03 01 00 00 EF'));
  });

  test('ANC', () {
    expect(buildAnc(1, AncMode.adaptive, 0), h('FE DC BA C0 FF 00 06 01 17 03 01 05 00 EF'));
    expect(buildAnc(2, AncMode.off, 0), h('FE DC BA C0 FF 00 06 02 17 03 02 00 00 EF'));
    expect(ancBytes(AncMode.antiWind, 5), [1, 4, 0]);
    expect(ancBytes(AncMode.indoor, 9), [1, 1, 2]);
    expect(ancBytes(AncMode.transparency, 0), [3, 2, 0]);
    expect(ancBytes(AncMode.transparency, 3), [3, 1, 3]);
  });

  test('decodificar ANC', () {
    expect(decodeAnc(2, 0, 0)!.mode, AncMode.off);
    expect(decodeAnc(1, 5, 0)!.mode, AncMode.adaptive);
    expect(decodeAnc(1, 3, 1)!.level, 1);
    expect(decodeAnc(3, 1, 4)!.mode, AncMode.transparency);
    expect(decodeAnc(9, 9, 9), isNull);
    expect(findAncBytes([0x00, 0x17, 0x03, 0x01, 0x04, 0x00]), [1, 4, 0]);
  });

  test('parser reensambla tramas fragmentadas y varias juntas', () {
    final resp = h('FE DC BA 00 FF 00 07 00 01 17 03 01 04 00 EF');
    final p = RcspParser();
    expect(p.feed(resp.sublist(0, 6)), isEmpty);
    final out = p.feed(resp.sublist(6));
    expect(out.length, 1);
    expect(out[0].isResponse, true);
    expect(out[0].opCode, 0xFF);
    expect(out[0].params, [0x00, 0x01, 0x17, 0x03, 0x01, 0x04, 0x00]);

    final p2 = RcspParser();
    final two = p2.feed([0x99, ...resp, ...resp]);
    expect(two.length, 2);
  });

  test('ACK', () {
    expect(buildAck(0xFF, 7), h('FE DC BA 00 FF 00 02 00 07 EF'));
  });

  test('atributos ADV', () {
    final attrs = parseAdvAttrs([0x02, 0x00, 0x55, 0x02, 0x05, 0x02]);
    expect(attrs[0], [0x55]);
    expect(attrs[5], [0x02]);
    expect(decodeBattery([0x55])!.percent, 0x55);
    expect(decodeBattery([0xD5])!.charging, true);
  });
}
