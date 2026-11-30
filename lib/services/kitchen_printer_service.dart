import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/models.dart';

enum PrinterConnectionType {
  bluetooth('bluetooth', 'Bluetooth'),
  network('network', 'Rete Wi-Fi / LAN');

  final String dbValue;
  final String label;
  const PrinterConnectionType(this.dbValue, this.label);

  static PrinterConnectionType fromString(String? value) {
    return PrinterConnectionType.values.firstWhere(
          (e) => e.dbValue == value,
      orElse: () => PrinterConnectionType.bluetooth,
    );
  }
}

class PairedBluetoothDevice {
  final String name;
  final String macAddress;

  const PairedBluetoothDevice({
    required this.name,
    required this.macAddress,
  });
}

class SavedPrinterConfig {
  final PrinterConnectionType type;
  final String? bluetoothMac;
  final String? bluetoothName;
  final String? networkIp;
  final int networkPort;
  final int paperWidthMm; // 58 o 80
  final int copies;

  const SavedPrinterConfig({
    required this.type,
    this.bluetoothMac,
    this.bluetoothName,
    this.networkIp,
    this.networkPort = 9100,
    this.paperWidthMm = 80,
    this.copies = 1,
  });

  bool get isConfigured {
    if (type == PrinterConnectionType.bluetooth) {
      return bluetoothMac != null && bluetoothMac!.trim().isNotEmpty;
    }
    return networkIp != null && networkIp!.trim().isNotEmpty;
  }

  String get displayLabel {
    if (!isConfigured) return 'Nessuna stampante';
    if (type == PrinterConnectionType.bluetooth) {
      return '${bluetoothName ?? "Stampante BT"} ($paperWidthMm mm)';
    }
    return '$networkIp:$networkPort ($paperWidthMm mm)';
  }
}

class KitchenPrinterService {
  KitchenPrinterService._();
  static final KitchenPrinterService instance = KitchenPrinterService._();

  static const MethodChannel _btChannel =
  MethodChannel('me.manuelzampatori.pizzeria_centrale/bluetooth_printer');

  static const _kTypeKey = 'kitchen_printer_type_v1';
  static const _kBtMacKey = 'kitchen_printer_bt_mac_v1';
  static const _kBtNameKey = 'kitchen_printer_bt_name_v1';
  static const _kNetIpKey = 'kitchen_printer_net_ip_v1';
  static const _kNetPortKey = 'kitchen_printer_net_port_v1';
  static const _kPaperMmKey = 'kitchen_printer_paper_mm_v1';
  static const _kCopiesKey = 'kitchen_printer_copies_v1';

  Future<void> _ensureBluetoothPermission() async {
    if (kIsWeb || !Platform.isAndroid) return;

    final statuses = await [
      Permission.bluetoothConnect,
      Permission.bluetoothScan,
    ].request();

    if (statuses[Permission.bluetoothConnect]?.isGranted != true) {
      throw Exception(
        'Permesso Bluetooth negato dal sistema. Abilita "Dispositivi nelle vicinanze" nelle impostazioni.',
      );
    }
  }

  Future<SavedPrinterConfig> loadConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final rawType = prefs.getString(_kTypeKey);
    return SavedPrinterConfig(
      type: PrinterConnectionType.fromString(rawType),
      bluetoothMac: prefs.getString(_kBtMacKey),
      bluetoothName: prefs.getString(_kBtNameKey),
      networkIp: prefs.getString(_kNetIpKey),
      networkPort: prefs.getInt(_kNetPortKey) ?? 9100,
      paperWidthMm: prefs.getInt(_kPaperMmKey) ?? 80,
      copies: (prefs.getInt(_kCopiesKey) ?? 1).clamp(1, 3),
    );
  }

  Future<void> saveConfig(SavedPrinterConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kTypeKey, config.type.dbValue);
    if (config.bluetoothMac != null) {
      await prefs.setString(_kBtMacKey, config.bluetoothMac!.trim());
    } else {
      await prefs.remove(_kBtMacKey);
    }
    if (config.bluetoothName != null) {
      await prefs.setString(_kBtNameKey, config.bluetoothName!.trim());
    } else {
      await prefs.remove(_kBtNameKey);
    }
    if (config.networkIp != null) {
      await prefs.setString(_kNetIpKey, config.networkIp!.trim());
    } else {
      await prefs.remove(_kNetIpKey);
    }
    await prefs.setInt(_kNetPortKey, config.networkPort);
    await prefs.setInt(_kPaperMmKey, config.paperWidthMm);
    await prefs.setInt(_kCopiesKey, config.copies.clamp(1, 3));
  }

  Future<List<PairedBluetoothDevice>> getPairedBluetoothDevices() async {
    if (kIsWeb || !Platform.isAndroid) {
      throw Exception('La stampa Bluetooth è disponibile solo su Android.');
    }

    await _ensureBluetoothPermission();

    try {
      final rawList =
      await _btChannel.invokeMethod<List<dynamic>>('getPairedDevices');
      if (rawList == null) return [];
      return rawList
          .map((item) {
        final map = Map<String, dynamic>.from(item as Map);
        return PairedBluetoothDevice(
          name: (map['name'] as String? ?? 'Stampante Bluetooth').trim(),
          macAddress: (map['macAddress'] as String? ?? '').trim(),
        );
      })
          .where((d) => d.macAddress.isNotEmpty)
          .toList();
    } on PlatformException catch (e) {
      throw Exception(e.message ?? 'Errore lettura dispositivi Bluetooth.');
    }
  }

  /// Stampa la comanda cucina per un ordine
  Future<void> printKitchenOrder(PizzeriaOrder order) async {
    final config = await loadConfig();
    if (!config.isConfigured) {
      throw Exception('Stampante non configurata.');
    }

    final singleTicketBytes = _buildKitchenTicketBytes(
      order: order,
      paperWidthMm: config.paperWidthMm,
    );

    final allBytes = <int>[];
    for (int i = 0; i < config.copies; i++) {
      allBytes.addAll(singleTicketBytes);
    }

    await _sendRawBytes(config, allBytes);
  }

  /// Stampa uno scontrino di prova per verificare il collegamento
  Future<void> printTestTicket(SavedPrinterConfig config) async {
    if (!config.isConfigured) {
      throw Exception('Seleziona una stampante prima di fare la prova.');
    }
    final bytes = _buildTestTicketBytes(paperWidthMm: config.paperWidthMm);
    await _sendRawBytes(config, bytes);
  }

  Future<void> _sendRawBytes(
      SavedPrinterConfig config,
      List<int> bytes,
      ) async {
    if (config.type == PrinterConnectionType.network) {
      if (kIsWeb) {
        throw Exception('La stampa diretta TCP non è supportata su Web.');
      }
      final ip = config.networkIp!.trim();
      Socket? socket;
      try {
        socket = await Socket.connect(
          ip,
          config.networkPort,
          timeout: const Duration(seconds: 4),
        );
        socket.add(bytes);
        await socket.flush();
        await Future.delayed(const Duration(milliseconds: 250));
      } on SocketException {
        throw Exception(
          'Impossibile raggiungere la stampante su $ip:${config.networkPort}',
        );
      } finally {
        await socket?.close();
      }
      return;
    }

    if (kIsWeb || !Platform.isAndroid) {
      throw Exception('La stampa Bluetooth è disponibile solo su Android.');
    }

    await _ensureBluetoothPermission();

    try {
      await _btChannel.invokeMethod('printBytes', {
        'macAddress': config.bluetoothMac!.trim(),
        'bytes': Uint8List.fromList(bytes),
      });
    } on PlatformException catch (e) {
      throw Exception(
        e.message ?? 'Errore invio dati alla stampante Bluetooth.',
      );
    }
  }

  List<int> _buildTestTicketBytes({required int paperWidthMm}) {
    final cols = paperWidthMm == 58 ? 32 : 48;
    final b = _EscPosBuilder(cols);

    b.init();
    b.alignCenter();
    b.bold(true);
    b.doubleSize(true);
    b.line('PROVA STAMPANTE');
    b.line('CUCINA OK');
    b.doubleSize(false);
    b.bold(false);
    b.separator('=');
    b.line('Formato carta: $paperWidthMm mm ($cols col.)');
    b.line('Data: ${DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now())}');
    b.separator('=');
    b.feed(4);
    b.cut();
    return b.bytes;
  }

  List<int> _buildKitchenTicketBytes({
    required PizzeriaOrder order,
    required int paperWidthMm,
  }) {
    final cols = paperWidthMm == 58 ? 32 : 48;
    final b = _EscPosBuilder(cols);

    final timeStr = DateFormat('HH:mm').format(order.scheduledFor);
    final dateStr = DateFormat('dd/MM/yyyy').format(order.scheduledFor);
    final createdStr = DateFormat('HH:mm').format(order.createdAt);
    final serviceLabel = order.deliveryType == DeliveryType.consegna
        ? 'CONSEGNA DOMICILIO'
        : 'RITIRO AL BANCO';
    final totalPieces =
    order.items.fold<int>(0, (sum, item) => sum + item.quantity);

    b.init();

    // Intestazione comanda
    b.alignCenter();
    b.bold(true);
    b.line('*** COMANDA CUCINA ***');
    b.doubleSize(true);
    b.line('ORDINE #${order.orderNumber}');
    b.line('ORE $timeStr');
    b.doubleSize(false);
    b.line('$serviceLabel (${order.source.label.toUpperCase()})');
    b.bold(false);
    b.line('Data: $dateStr  (ric. $createdStr)');
    b.separator('=');

    // Dati cliente
    b.alignLeft();
    b.bold(true);
    b.wrappedLine('Cliente: ${order.customerName}');
    b.bold(false);
    if (order.customerPhone.isNotEmpty) {
      b.wrappedLine('Tel: ${order.customerPhone}');
    }
    if (order.deliveryType == DeliveryType.consegna &&
        order.deliveryAddress.isNotEmpty) {
      b.wrappedLine('Indirizzo: ${order.deliveryAddress}');
    }

    b.separator('=');
    b.bold(true);
    b.line('COSA PREPARARE ($totalPieces pz):');
    b.bold(false);
    b.separator('-');

    // Elenco prodotti da cucinare
    for (final item in order.items) {
      b.bold(true);
      b.doubleHeight(true);
      b.wrappedLine('${item.quantity}x ${item.name.toUpperCase()}');
      b.doubleHeight(false);
      b.bold(false);

      if (item.addedIngredients.isNotEmpty) {
        b.bold(true);
        b.wrappedLine('   + ${item.addedIngredients.join(', ')}');
        b.bold(false);
      }
      if (item.removedIngredients.isNotEmpty) {
        b.bold(true);
        b.wrappedLine('   - SENZA ${item.removedIngredients.join(', ')}');
        b.bold(false);
      }
      if (item.notes.isNotEmpty) {
        b.wrappedLine('   Nota: ${item.notes}');
      }
      b.emptyLine();
    }

    // Note generali ordine
    if (order.notes.trim().isNotEmpty) {
      b.separator('=');
      b.bold(true);
      b.line('NOTE ORDINE:');
      b.wrappedLine(order.notes.trim());
      b.bold(false);
    }

    // Riepilogo finale pagamento
    b.separator('=');
    b.bold(true);
    final totalStr = order.totalAmount.toStringAsFixed(2);
    if (order.isPaid) {
      b.line('PAGATO (${order.paymentMethod.label}) - EUR $totalStr');
    } else {
      b.line('DA INCASSARE: EUR $totalStr (${order.paymentMethod.label})');
    }
    b.bold(false);

    b.alignCenter();
    b.line('Stampato alle ${DateFormat('HH:mm').format(DateTime.now())}');
    b.feed(4);
    b.cut();

    return b.bytes;
  }
}

class _EscPosBuilder {
  final int maxCols;
  final List<int> bytes = [];
  bool _isDoubleWidth = false;

  _EscPosBuilder(this.maxCols);

  void init() {
    bytes.addAll([0x1B, 0x40]);
    _isDoubleWidth = false;
  }

  void alignLeft() => bytes.addAll([0x1B, 0x61, 0x00]);
  void alignCenter() => bytes.addAll([0x1B, 0x61, 0x01]);

  void bold(bool on) => bytes.addAll([0x1B, 0x45, on ? 0x01 : 0x00]);

  void doubleHeight(bool on) {
    _isDoubleWidth = false;
    bytes.addAll([0x1D, 0x21, on ? 0x01 : 0x00]);
  }

  void doubleSize(bool on) {
    _isDoubleWidth = on;
    bytes.addAll([0x1D, 0x21, on ? 0x11 : 0x00]);
  }

  void emptyLine() => bytes.add(0x0A);

  void separator(String char) {
    final effectiveCols = _isDoubleWidth ? (maxCols ~/ 2) : maxCols;
    line(char * effectiveCols);
  }

  void line(String text) {
    final clean = _sanitizeItalianAscii(text);
    bytes.addAll(clean.codeUnits);
    bytes.add(0x0A);
  }

  void wrappedLine(String text) {
    final effectiveCols = _isDoubleWidth ? (maxCols ~/ 2) : maxCols;
    final clean = _sanitizeItalianAscii(text);
    if (clean.length <= effectiveCols) {
      line(clean);
      return;
    }

    final words = clean.split(' ');
    var current = '';
    for (final word in words) {
      if (current.isEmpty) {
        if (word.length <= effectiveCols) {
          current = word;
        } else {
          for (int i = 0; i < word.length; i += effectiveCols) {
            final end = (i + effectiveCols < word.length)
                ? i + effectiveCols
                : word.length;
            line(word.substring(i, end));
          }
        }
      } else if (current.length + 1 + word.length <= effectiveCols) {
        current = '$current $word';
      } else {
        line(current);
        current = word;
      }
    }
    if (current.isNotEmpty) {
      line(current);
    }
  }

  void feed(int lines) {
    bytes.addAll([0x1B, 0x64, lines.clamp(1, 10)]);
  }

  void cut() {
    bytes.addAll([0x1D, 0x56, 0x42, 0x00]);
  }

  String _sanitizeItalianAscii(String input) {
    return input
        .replaceAll('€', 'EUR ')
        .replaceAll('à', "a'")
        .replaceAll('è', "e'")
        .replaceAll('é', "e'")
        .replaceAll('ì', "i'")
        .replaceAll('ò', "o'")
        .replaceAll('ù', "u'")
        .replaceAll('À', "A'")
        .replaceAll('È', "E'")
        .replaceAll('É', "E'")
        .replaceAll('Ì', "I'")
        .replaceAll('Ò', "O'")
        .replaceAll('Ù', "U'")
        .replaceAll('°', 'o')
        .replaceAll(RegExp(r'[^\x20-\x7E]'), '');
  }
}