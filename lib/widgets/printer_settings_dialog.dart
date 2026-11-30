import 'package:flutter/material.dart';
import '../services/kitchen_printer_service.dart';
import '../theme/app_theme.dart';

Future<bool> showPrinterSettingsDialog(BuildContext context) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (_) => const _PrinterSettingsDialog(),
  );
  return result == true;
}

class _PrinterSettingsDialog extends StatefulWidget {
  const _PrinterSettingsDialog();

  @override
  State<_PrinterSettingsDialog> createState() => _PrinterSettingsDialogState();
}

class _PrinterSettingsDialogState extends State<_PrinterSettingsDialog> {
  PrinterConnectionType _type = PrinterConnectionType.bluetooth;
  List<PairedBluetoothDevice> _btDevices = [];
  String? _selectedBtMac;
  String? _selectedBtName;
  String? _btError;
  bool _loadingBt = false;

  final _ipCtrl = TextEditingController();
  final _portCtrl = TextEditingController(text: '9100');

  int _paperWidthMm = 80;
  int _copies = 1;
  bool _loadingConfig = true;
  bool _isTesting = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _ipCtrl.dispose();
    _portCtrl.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final cfg = await KitchenPrinterService.instance.loadConfig();
    if (!mounted) return;
    setState(() {
      _type = cfg.type;
      _selectedBtMac = cfg.bluetoothMac;
      _selectedBtName = cfg.bluetoothName;
      _ipCtrl.text = cfg.networkIp ?? '';
      _portCtrl.text = cfg.networkPort.toString();
      _paperWidthMm = cfg.paperWidthMm;
      _copies = cfg.copies;
      _loadingConfig = false;
    });
    if (_type == PrinterConnectionType.bluetooth) {
      await _scanPairedBluetooth();
    }
  }

  Future<void> _scanPairedBluetooth() async {
    setState(() {
      _loadingBt = true;
      _btError = null;
    });
    try {
      final devices =
      await KitchenPrinterService.instance.getPairedBluetoothDevices();
      if (!mounted) return;
      setState(() {
        _btDevices = devices;
        if (_selectedBtMac == null && devices.isNotEmpty) {
          _selectedBtMac = devices.first.macAddress;
          _selectedBtName = devices.first.name;
        }
        _loadingBt = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _btError = e.toString().replaceFirst('Exception: ', '');
        _loadingBt = false;
      });
    }
  }

  SavedPrinterConfig _buildCurrentConfig() {
    return SavedPrinterConfig(
      type: _type,
      bluetoothMac: _selectedBtMac,
      bluetoothName: _selectedBtName,
      networkIp: _ipCtrl.text.trim(),
      networkPort: int.tryParse(_portCtrl.text.trim()) ?? 9100,
      paperWidthMm: _paperWidthMm,
      copies: _copies,
    );
  }

  Future<void> _testPrint() async {
    final cfg = _buildCurrentConfig();
    if (!cfg.isConfigured) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Seleziona o inserisci una stampante prima di provare.'),
        ),
      );
      return;
    }

    setState(() => _isTesting = true);
    try {
      await KitchenPrinterService.instance.printTestTicket(cfg);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.moneyGreen,
          content: Text(
            'Stampa di prova inviata!',
            style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.toStartRed,
          content: Text(e.toString().replaceFirst('Exception: ', '')),
        ),
      );
    } finally {
      if (mounted) setState(() => _isTesting = false);
    }
  }

  Future<void> _saveAndClose() async {
    final cfg = _buildCurrentConfig();
    if (!cfg.isConfigured) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Configura una stampante Bluetooth o un indirizzo IP.'),
        ),
      );
      return;
    }
    await KitchenPrinterService.instance.saveConfig(cfg);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.print, color: AppTheme.toCompleteYellow),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Stampante Cucina',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: _loadingConfig
          ? const SizedBox(
        height: 120,
        child: Center(child: CircularProgressIndicator()),
      )
          : SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Tipo collegamento:',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: AppTheme.textMuted,
              ),
            ),
            const SizedBox(height: 6),
            SegmentedButton<PrinterConnectionType>(
              segments: const [
                ButtonSegment(
                  value: PrinterConnectionType.bluetooth,
                  icon: Icon(Icons.bluetooth, size: 18),
                  label: Text('Bluetooth'),
                ),
                ButtonSegment(
                  value: PrinterConnectionType.network,
                  icon: Icon(Icons.wifi, size: 18),
                  label: Text('Wi-Fi / LAN'),
                ),
              ],
              selected: {_type},
              onSelectionChanged: (sel) {
                setState(() => _type = sel.first);
                if (_type == PrinterConnectionType.bluetooth &&
                    _btDevices.isEmpty) {
                  _scanPairedBluetooth();
                }
              },
            ),
            const SizedBox(height: 14),
            if (_type == PrinterConnectionType.bluetooth) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Dispositivi associati:',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.textMuted,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _loadingBt ? null : _scanPairedBluetooth,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Aggiorna'),
                  ),
                ],
              ),
              if (_loadingBt)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_btError != null)
                Text(
                  _btError!,
                  style: const TextStyle(
                    color: AppTheme.toStartRed,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                )
              else if (_btDevices.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceElevated,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppTheme.cardBorder),
                    ),
                    child: const Text(
                      'Nessuna stampante Bluetooth trovata.\nAssocia prima la stampante dalle Impostazioni Bluetooth di Android 5.1, poi premi Aggiorna.',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.textMuted,
                      ),
                    ),
                  )
                else
                  ..._btDevices.map((device) {
                    final selected = _selectedBtMac == device.macAddress;
                    return RadioListTile<String>(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      activeColor: AppTheme.moneyGreen,
                      value: device.macAddress,
                      groupValue: _selectedBtMac,
                      title: Text(
                        device.name.isNotEmpty
                            ? device.name
                            : 'Stampante Bluetooth',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                      subtitle: Text(
                        device.macAddress,
                        style: const TextStyle(fontSize: 11),
                      ),
                      onChanged: (val) {
                        setState(() {
                          _selectedBtMac = val;
                          _selectedBtName = device.name;
                        });
                      },
                      secondary: selected
                          ? const Icon(Icons.check_circle,
                          color: AppTheme.moneyGreen)
                          : null,
                    );
                  }),
            ] else ...[
              TextField(
                controller: _ipCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Indirizzo IP stampante *',
                  hintText: 'Es. 192.168.1.200',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _portCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Porta TCP (default 9100)',
                ),
              ),
            ],
            const SizedBox(height: 14),
            const Text(
              'Larghezza rotolo carta:',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: AppTheme.textMuted,
              ),
            ),
            const SizedBox(height: 6),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 58, label: Text('58 mm')),
                ButtonSegment(value: 80, label: Text('80 mm')),
              ],
              selected: {_paperWidthMm},
              onSelectionChanged: (sel) =>
                  setState(() => _paperWidthMm = sel.first),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Copie per stampa:',
                  style: TextStyle(fontSize: 13),
                ),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 1, label: Text('1')),
                    ButtonSegment(value: 2, label: Text('2')),
                  ],
                  selected: {_copies},
                  onSelectionChanged: (sel) =>
                      setState(() => _copies = sel.first),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _isTesting ? null : _testPrint,
                icon: _isTesting
                    ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
                    : const Icon(Icons.receipt_long, size: 18),
                label: Text(
                  _isTesting ? 'STAMPA IN CORSO...' : 'STAMPA DI PROVA',
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Annulla'),
        ),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.moneyGreen,
            foregroundColor: Colors.black,
          ),
          onPressed: _saveAndClose,
          icon: const Icon(Icons.save_outlined),
          label: const Text('Salva'),
        ),
      ],
    );
  }
}