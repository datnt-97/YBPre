import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../../app/theme/app_theme.dart';

class ScannedProxyConfig {
  const ScannedProxyConfig({required this.url, this.apiKey});
  final String url;
  final String? apiKey;
}

class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({super.key});

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _handled = false;
  bool _torchOn = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue?.trim();
      if (raw == null || raw.isEmpty) continue;

      // Support JSON QR payload: {"url": "https://...", "key": "..."}
      if (raw.startsWith('{')) {
        try {
          final map = jsonDecode(raw) as Map<String, dynamic>;
          final url = (map['url'] as String?)?.trim() ?? '';
          final key = (map['key'] as String?)?.trim();
          if (url.startsWith('http://') || url.startsWith('https://')) {
            _handled = true;
            Navigator.of(context).pop<ScannedProxyConfig>(
              ScannedProxyConfig(
                url: url.replaceAll(RegExp(r'/+$'), ''),
                apiKey: key,
              ),
            );
            return;
          }
        } catch (_) {}
      }

      // Support plain URL QR payload
      if (raw.startsWith('http://') || raw.startsWith('https://')) {
        _handled = true;
        Navigator.of(context).pop<ScannedProxyConfig>(
          ScannedProxyConfig(url: raw.replaceAll(RegExp(r'/+$'), '')),
        );
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: const Text('Quét QR Server Nhạc'),
        actions: [
          IconButton(
            icon: Icon(
              _torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded,
            ),
            onPressed: () {
              setState(() => _torchOn = !_torchOn);
              _controller.toggleTorch();
            },
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
          ),
          Center(
            child: Container(
              width: 250,
              height: 250,
              decoration: BoxDecoration(
                border: Border.all(color: AppTheme.primaryAccent, width: 3),
                borderRadius: BorderRadius.circular(20),
              ),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 48,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Text(
                'Đưa camera vào mã QR trên trang chủ server\n(tự động điền cả URL và mật khẩu bảo mật)',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white, fontSize: 13.5),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
