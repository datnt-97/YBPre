import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/providers.dart';
import '../../core/audio/yb_audio_handler.dart';
import '../../core/services/download_service.dart';
import '../../core/services/youtube_service.dart';
import '../player/equalizer_sheet.dart';
import 'qr_scanner_screen.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final eqPreset =
        ref.watch(eqPresetProvider).asData?.value ?? EqualizerPreset.flat;
    final offlineBytes =
        ref.watch(offlineStorageBytesProvider).asData?.value ?? 0;
    final appInfo = ref.watch(appInfoProvider).asData?.value;
    final versionLabel = appInfo != null
        ? 'v${appInfo.version} (Build ${appInfo.buildNumber})'
        : 'v1.5.0';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Cài đặt'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  versionLabel,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 100),
        children: [
          const _SettingsSectionTitle('Âm thanh & DSP Nâng cao'),
          ListTile(
            leading: const Icon(Icons.dns_rounded),
            title: const Text('Audio Proxy Server (Chống 403)'),
            subtitle: Text(
              settings.proxyBaseUrl.isEmpty
                  ? 'Đang tắt (Chạy trực tiếp Client-side)'
                  : '${settings.proxyBaseUrl}${settings.proxyApiKey.isNotEmpty ? ' • 🔒 Đã đặt mật khẩu' : ''}',
            ),
            trailing: IconButton(
              tooltip: 'Quét mã QR Server',
              icon: const Icon(Icons.qr_code_scanner_rounded),
              onPressed: () => _scanQrAndApply(context, ref, notifier),
            ),
            onTap: () => _showProxyDialog(
              context,
              ref,
              settings.proxyBaseUrl,
              settings.proxyApiKey,
              notifier,
            ),
          ),
          ListTile(
            leading: const Icon(Icons.high_quality_rounded),
            title: const Text('Chất lượng âm thanh'),
            subtitle: Text(_qualityLabel(settings.audioQuality)),
            onTap: () =>
                _showQualityDialog(context, settings.audioQuality, notifier),
          ),
          ListTile(
            leading: const Icon(Icons.equalizer_rounded),
            title: const Text('Equalizer & Tăng cường âm thanh'),
            subtitle: Text('Đang chọn: ${eqPreset.label}'),
            onTap: () => showEqualizerSheet(context, ref),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.fast_forward_rounded),
            title: const Text('SponsorBlock (Bỏ đoạn không phải nhạc)'),
            subtitle: const Text(
              'Tự động tua qua đoạn intro, outro, lời nói trên MV YouTube',
            ),
            value: settings.sponsorBlockEnabled,
            onChanged: notifier.setSponsorBlockEnabled,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.auto_awesome_rounded),
            title: const Text('Smart Autoplay (Phát tiếp hợp gu)'),
            subtitle: const Text(
              'Tự động thêm nhạc dựa trên thuật toán cá nhân hóa khi hết hàng đợi',
            ),
            value: settings.smartAutoplay,
            onChanged: notifier.setSmartAutoplay,
          ),

          const Divider(),
          const _SettingsSectionTitle('Giao diện'),
          SwitchListTile(
            secondary: const Icon(Icons.palette_outlined),
            title: const Text('Dynamic Theme theo ảnh bìa'),
            subtitle: const Text(
              'Tự động trích xuất màu chủ đạo từ bìa album cho trình phát nhạc',
            ),
            value: settings.dynamicPlayerTheme,
            onChanged: notifier.setDynamicPlayerTheme,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.dark_mode_rounded),
            title: const Text('Chế độ AMOLED Đen Tuyền'),
            subtitle: const Text('Tiết kiệm pin tối đa trên màn hình OLED'),
            value: settings.amoledDark,
            onChanged: notifier.setAmoledDark,
          ),

          const Divider(),
          const _SettingsSectionTitle('Offline & Dữ liệu cá nhân'),
          ListTile(
            leading: const Icon(Icons.storage_rounded),
            title: const Text('Bộ nhớ nhạc Offline'),
            subtitle: Text('Đang sử dụng: ${formatBytes(offlineBytes)}'),
            trailing: TextButton(
              onPressed: () async {
                await ref.read(downloadsProvider.notifier).clearAll();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Đã xóa toàn bộ nhạc Offline')),
                  );
                }
              },
              child: const Text('Dọn dẹp'),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.refresh_rounded),
            title: const Text('Làm mới bảng tin cá nhân hóa'),
            subtitle: const Text('Tính toán lại gợi ý dựa trên lịch sử nghe gần đây'),
            onTap: () {
              ref.invalidate(homeFeedProvider);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Đã làm mới gợi ý cá nhân hóa!')),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.backup_rounded),
            title: const Text('Sao lưu Thư viện (JSON)'),
            subtitle: const Text('Sao chép dữ liệu Yêu thích & Playlist vào Clipboard'),
            onTap: () async {
              final json = await ref.read(databaseProvider).exportBackupJson();
              await Clipboard.setData(ClipboardData(text: json));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Đã sao chép bản sao lưu JSON vào bộ nhớ tạm!'),
                  ),
                );
              }
            },
          ),

          const Divider(),
          ListTile(
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.asset(
                'assets/icon/app_icon.png',
                width: 40,
                height: 40,
                fit: BoxFit.cover,
              ),
            ),
            title: Text(
              'YBPre Music $versionLabel',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              appInfo != null
                  ? 'Package: ${appInfo.packageName}\nYouTube Audio • Nghe nền • Offline • EQ • Dynamic Theme'
                  : 'YouTube Audio • Nghe nền • Offline • EQ • Dynamic Theme',
            ),
            isThreeLine: appInfo != null,
          ),
        ],
      ),
    );
  }

  String _qualityLabel(AudioQuality q) {
    return switch (q) {
      AudioQuality.low => 'Tiết kiệm dữ liệu (Thấp)',
      AudioQuality.medium => 'Cân bằng (Trung bình)',
      AudioQuality.high => 'Chất lượng cao nhất (Opus/AAC)',
    };
  }

  Future<void> _scanQrAndApply(
    BuildContext context,
    WidgetRef ref,
    SettingsNotifier notifier,
  ) async {
    final scanned = await Navigator.of(context).push<ScannedProxyConfig>(
      MaterialPageRoute<ScannedProxyConfig>(
        builder: (_) => const QrScannerScreen(),
      ),
    );
    if (scanned == null || scanned.url.isEmpty) return;

    await notifier.setProxyConfig(scanned.url, apiKey: scanned.apiKey);
    ref.invalidate(homeFeedProvider);

    String statusText = 'Đã cập nhật server: ${scanned.url}';
    try {
      final dio = ref.read(youtubeServiceProvider).dio;
      final res = await dio.get<Map<String, dynamic>>('${scanned.url}/health');
      if (res.statusCode == 200 && res.data?['status'] == 'ok') {
        final secured = (scanned.apiKey?.isNotEmpty ?? false) ? ' (🔒 có mật khẩu)' : '';
        statusText = 'Kết nối Server thành công$secured: ${scanned.url}';
      }
    } catch (_) {
      statusText = 'Đã lưu URL: ${scanned.url} (chưa kiểm tra được /health)';
    }

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(statusText)),
      );
    }
  }

  void _showProxyDialog(
    BuildContext context,
    WidgetRef ref,
    String currentUrl,
    String currentKey,
    SettingsNotifier notifier,
  ) {
    final urlCtrl = TextEditingController(text: currentUrl);
    final keyCtrl = TextEditingController(text: currentKey);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cấu hình Audio Proxy Server'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: urlCtrl,
              decoration: const InputDecoration(
                labelText: 'Server URL',
                hintText: 'https://xxxx.trycloudflare.com hoặc http://100.72.159.51:8787',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: keyCtrl,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Mật khẩu Server (API_PASSWORD)',
                hintText: 'Để trống nếu server không đặt mật khẩu',
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.qr_code_scanner_rounded, size: 16),
                  label: const Text('Quét QR'),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _scanQrAndApply(context, ref, notifier);
                  },
                ),
                ActionChip(
                  avatar: const Icon(Icons.vpn_lock_rounded, size: 16),
                  label: const Text('Tailscale PC0L02'),
                  onPressed: () {
                    urlCtrl.text = 'http://100.72.159.51:8787';
                  },
                ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () {
              notifier.setProxyConfig(urlCtrl.text, apiKey: keyCtrl.text);
              ref.invalidate(homeFeedProvider);
              Navigator.pop(ctx);
            },
            child: const Text('Lưu'),
          ),
        ],
      ),
    );
  }

  void _showQualityDialog(
    BuildContext context,
    AudioQuality current,
    SettingsNotifier notifier,
  ) {
    showDialog<void>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Chọn chất lượng âm thanh'),
        children: AudioQuality.values.map((q) {
          return SimpleDialogOption(
            onPressed: () {
              notifier.setAudioQuality(q);
              Navigator.pop(ctx);
            },
            child: Row(
              children: [
                Icon(
                  q == current
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  size: 20,
                ),
                const SizedBox(width: 12),
                Text(_qualityLabel(q)),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _SettingsSectionTitle extends StatelessWidget {
  const _SettingsSectionTitle(this.title);
  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.0,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}
