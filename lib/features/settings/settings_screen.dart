import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/developer_log.dart';
import '../../data/local/translation_credential_store.dart';
import '../../domain/card_tag_category.dart';
import '../../domain/japanese_asmr_entry.dart';
import '../../domain/price_tag_color_scheme.dart';
import '../media/image_ocr_service.dart';
import '../media/media_downloads_screen.dart';
import '../account/asmr_one_account_controller.dart';
import '../account/asmr_one_account_screen.dart';
import '../discover/price_tag_palette.dart';
import '../player/player_layout.dart';
import 'developer_logs_screen.dart';
import 'external_storage_access_tile.dart';
import 'app_settings_controller.dart';
import 'storage_usage_tile.dart';
import 'storage_management_screen.dart';
import 'storage_management_service.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    this.account,
    required this.defaultDiscoverySource,
    this.controller,
    this.developerLogs,
    this.translationCredentials,
    this.imageOcr,
    this.storageManagement,
  });

  final AsmrOneAccountController? account;
  final String defaultDiscoverySource;
  final AppSettingsController? controller;
  final DeveloperLogService? developerLogs;
  final TranslationCredentialStore? translationCredentials;
  final ImageOcrService? imageOcr;
  final StorageManagementService? storageManagement;

  @override
  Widget build(BuildContext context) {
    final listenables = <Listenable>[
      ...[controller].whereType<Listenable>(),
      ...[account].whereType<Listenable>(),
    ];
    return AnimatedBuilder(
      animation: listenables.isEmpty
          ? _SettingsListenable.instance
          : Listenable.merge(listenables),
      builder: (context, _) => ListView(
        key: const ValueKey('settings-list'),
        padding: EdgeInsets.fromLTRB(
          24,
          MediaQuery.paddingOf(context).top + 24,
          24,
          16 +
              mainShellBottomInset(
                null,
                safeAreaBottom: MediaQuery.paddingOf(context).bottom,
              ),
        ),
        children: [
          Text('设置', style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 24),
          Text('账户', style: Theme.of(context).textTheme.titleMedium),
          Card(
            child: ListTile(
              key: const ValueKey('settings-asmr-one-account'),
              leading: const Icon(Icons.account_circle_outlined),
              title: const Text('ASMR.ONE 账户'),
              subtitle: Text(
                account == null
                    ? '账户功能暂不可用'
                    : account!.token == null
                    ? '登录后可同步作品目录，并关联云端资料'
                    : '已登录：${account!.userName ?? 'ASMR.ONE 用户'}',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: account == null
                  ? null
                  : () => showModalBottomSheet<void>(
                      context: context,
                      useRootNavigator: true,
                      isScrollControlled: true,
                      builder: (_) =>
                          AsmrOneAccountScreen(controller: account!),
                    ),
            ),
          ),
          const SizedBox(height: 24),
          Text('发现与外观', style: Theme.of(context).textTheme.titleMedium),
          DropdownButtonFormField<String>(
            isExpanded: true,
            key: ValueKey(
              'settings-default-source-${controller?.settings.defaultSource ?? defaultDiscoverySource}',
            ),
            initialValue:
                controller?.settings.defaultSource ?? defaultDiscoverySource,
            decoration: const InputDecoration(labelText: '默认数据源'),
            items: const [
              DropdownMenuItem(value: 'eara', child: Text('Eara')),
              DropdownMenuItem(value: 'asmr-one', child: Text('ASMR.ONE')),
              DropdownMenuItem(
                value: japaneseAsmrSourceKey,
                child: Text('Japanese ASMR'),
              ),
            ],
            onChanged: controller == null
                ? null
                : (v) {
                    if (v != null) controller!.setDefaultSource(v);
                  },
          ),
          DropdownButtonFormField<String>(
            isExpanded: true,
            key: ValueKey(
              'settings-theme-mode-${controller?.settings.themeMode ?? 'system'}',
            ),
            initialValue: controller?.settings.themeMode ?? 'system',
            decoration: const InputDecoration(labelText: '主题'),
            items: const [
              DropdownMenuItem(value: 'system', child: Text('跟随系统')),
              DropdownMenuItem(value: 'light', child: Text('浅色')),
              DropdownMenuItem(value: 'dark', child: Text('深色')),
            ],
            onChanged: controller == null
                ? null
                : (v) {
                    if (v != null) controller!.setThemeMode(v);
                  },
          ),
          RadioGroup<PriceTagColorScheme>(
            groupValue:
                controller?.settings.priceTagColorScheme ??
                PriceTagColorScheme.fiveAnchors,
            onChanged: (scheme) {
              if (scheme != null) controller?.setPriceTagColorScheme(scheme);
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final scheme in PriceTagColorScheme.values)
                  _PriceTagSchemeCard(
                    scheme: scheme,
                    enabled: controller != null,
                  ),
              ],
            ),
          ),
          Card(
            child: ListTile(
              key: const ValueKey('settings-card-metadata'),
              leading: const Icon(Icons.view_agenda_outlined),
              title: const Text('卡片信息显示与排序'),
              subtitle: const Text('选择标签字段、调整顺序'),
              trailing: const Icon(Icons.chevron_right),
              onTap: controller == null
                  ? null
                  : () => _openCardMetadataSettings(context, controller!),
            ),
          ),
          SwitchListTile(
            key: const ValueKey('settings-weekly-popular'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.local_fire_department_outlined),
            title: const Text('显示热门作品'),
            subtitle: const Text('登录后在首页显示 ASMR.ONE 热门作品；当前接口不是周榜'),
            value: controller?.settings.showWeeklyPopular ?? true,
            onChanged: controller?.setShowWeeklyPopular,
          ),
          SwitchListTile(
            key: const ValueKey('settings-personalized-recommendations'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.recommend_outlined),
            title: const Text('显示个性化推荐'),
            subtitle: const Text('在 ASMR.ONE 首页显示根据收听偏好生成的作品'),
            value: controller?.settings.showPersonalizedRecommendations ?? true,
            onChanged: controller?.setShowPersonalizedRecommendations,
          ),
          SwitchListTile(
            key: const ValueKey('settings-similar-works'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.explore_outlined),
            title: const Text('显示相似作品'),
            subtitle: const Text('在 ASMR.ONE 作品详情页显示相似作品'),
            value: controller?.settings.showSimilarWorks ?? true,
            onChanged: controller?.setShowSimilarWorks,
          ),
          DropdownButtonFormField<String>(
            isExpanded: true,
            key: ValueKey(
              'settings-content-language-${controller?.settings.contentLanguage ?? 'all'}',
            ),
            initialValue: controller?.settings.contentLanguage ?? 'all',
            decoration: const InputDecoration(labelText: '作品语言筛选'),
            items: const [
              DropdownMenuItem(value: 'all', child: Text('全部语言')),
              DropdownMenuItem(value: 'ja', child: Text('日语')),
              DropdownMenuItem(value: 'zh-CN', child: Text('简体中文')),
              DropdownMenuItem(value: 'zh-TW', child: Text('繁体中文')),
              DropdownMenuItem(value: 'en', child: Text('英语')),
            ],
            onChanged: controller == null
                ? null
                : (value) {
                    if (value != null) {
                      controller!.setContentLanguage(value);
                    }
                  },
          ),
          if (account?.isLoggedIn == true) ...[
            DropdownButtonFormField<String?>(
              isExpanded: true,
              key: ValueKey(
                'settings-default-cloud-playlist-${controller?.settings.defaultCloudPlaylistId ?? ''}',
              ),
              initialValue: controller?.settings.defaultCloudPlaylistId,
              decoration: const InputDecoration(
                labelText: '默认云端播放列表',
                helperText: '在作品卡片菜单中可快速加入此歌单',
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('不指定'),
                ),
                for (final playlist in account!.cloudPlaylists)
                  DropdownMenuItem<String?>(
                    value: playlist.id,
                    child: Text(playlist.displayName),
                  ),
              ],
              onChanged: controller?.setDefaultCloudPlaylistId,
            ),
          ] else
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.playlist_add_outlined),
              title: Text('默认云端播放列表'),
              subtitle: Text('登录 ASMR.ONE 后选择默认歌单'),
            ),
          DropdownButtonFormField<String>(
            isExpanded: true,
            key: ValueKey(
              'settings-server-${controller?.settings.sourceServer ?? 'api.asmr.one'}',
            ),
            initialValue: controller?.settings.sourceServer ?? 'api.asmr.one',
            decoration: const InputDecoration(labelText: 'ASMR.ONE API 服务器'),
            items: const [
              DropdownMenuItem(value: 'api.asmr.one', child: Text('默认')),
              DropdownMenuItem(
                value: 'api.asmr-100.com',
                child: Text('镜像 100'),
              ),
              DropdownMenuItem(
                value: 'api.asmr-200.com',
                child: Text('镜像 200'),
              ),
              DropdownMenuItem(
                value: 'api.asmr-300.com',
                child: Text('镜像 300'),
              ),
            ],
            onChanged: controller == null
                ? null
                : (value) async {
                    if (value == null) return;
                    controller!.setSourceServer(value);
                  },
          ),
          SwitchListTile(
            key: const ValueKey('settings-dynamic-color'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.color_lens_outlined),
            title: const Text('Material You 动态取色'),
            subtitle: const Text('设备支持时使用系统提供的配色'),
            value: controller?.settings.useDynamicColor ?? true,
            onChanged: controller?.setUseDynamicColor,
          ),
          const SizedBox(height: 24),
          Text('翻译', style: Theme.of(context).textTheme.titleMedium),
          SwitchListTile(
            key: const ValueKey('settings-auto-translate-card-titles'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.translate_rounded),
            title: const Text('自动翻译卡片日语标题'),
            subtitle: const Text('首页和收藏页生效；关闭后可长按标题手动翻译'),
            value: controller?.settings.autoTranslateCardTitles ?? false,
            onChanged: controller?.setAutoTranslateCardTitles,
          ),
          DropdownButtonFormField<String>(
            isExpanded: true,
            key: ValueKey(
              'settings-translation-provider-${controller?.settings.translationProvider ?? 'google'}',
            ),
            initialValue: controller?.settings.translationProvider ?? 'google',
            decoration: const InputDecoration(labelText: '翻译服务'),
            items: const [
              DropdownMenuItem(
                value: 'google',
                child: Text('Google 翻译网页接口（免密实验）'),
              ),
              DropdownMenuItem(value: 'caiyun', child: Text('彩云小译网页接口（免密）')),
              DropdownMenuItem(
                value: 'openai-compatible',
                child: Text('通用大模型接口（OpenAI 兼容）'),
              ),
            ],
            onChanged: controller == null
                ? null
                : (value) {
                    if (value != null) {
                      unawaited(controller!.setTranslationProvider(value));
                    }
                  },
          ),
          DropdownButtonFormField<String>(
            isExpanded: true,
            key: ValueKey(
              'settings-translation-target-${controller?.settings.translationTargetLanguage ?? 'zh-CN'}',
            ),
            initialValue:
                controller?.settings.translationTargetLanguage ?? 'zh-CN',
            decoration: const InputDecoration(
              labelText: '翻译目标语言',
              helperText: '繁体中文及英语系统会自动匹配系统语言；其他语言使用此设置。',
            ),
            items: const [
              DropdownMenuItem(value: 'zh-CN', child: Text('简体中文')),
              DropdownMenuItem(value: 'zh-TW', child: Text('繁体中文')),
              DropdownMenuItem(value: 'en', child: Text('英语')),
            ],
            onChanged: controller == null
                ? null
                : (value) {
                    if (value != null) {
                      unawaited(
                        controller!.setTranslationTargetLanguage(value),
                      );
                    }
                  },
          ),
          _ImageOcrSettingsTile(service: imageOcr ?? imageOcrService),
          if (controller?.settings.translationProvider ==
              'openai-compatible') ...[
            ListTile(
              key: const ValueKey('settings-translation-llm-endpoint'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.link_outlined),
              title: const Text('大模型 API 地址'),
              subtitle: Text(
                controller?.settings.translationLlmEndpoint.isEmpty == true
                    ? '尚未设置'
                    : controller!.settings.translationLlmEndpoint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.edit_outlined),
              onTap: controller == null
                  ? null
                  : () => _editTranslationText(
                      context,
                      title: '大模型 API 地址',
                      initialValue: controller!.settings.translationLlmEndpoint,
                      hintText: '例如 https://example.com/v1/chat/completions',
                      onSave: controller!.setTranslationLlmEndpoint,
                    ),
            ),
            ListTile(
              key: const ValueKey('settings-translation-llm-model'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.memory_outlined),
              title: const Text('大模型名称'),
              subtitle: Text(
                controller?.settings.translationLlmModel.isEmpty == true
                    ? '尚未设置'
                    : controller!.settings.translationLlmModel,
              ),
              trailing: const Icon(Icons.edit_outlined),
              onTap: controller == null
                  ? null
                  : () => _editTranslationText(
                      context,
                      title: '大模型名称',
                      initialValue: controller!.settings.translationLlmModel,
                      hintText: '例如 gpt-4o-mini',
                      onSave: controller!.setTranslationLlmModel,
                    ),
            ),
            ListTile(
              key: const ValueKey('settings-translation-llm-key'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.key_outlined),
              title: const Text('大模型 API 密钥'),
              subtitle: const Text('密钥仅保存在 Android 安全存储中'),
              trailing: const Icon(Icons.edit_outlined),
              onTap: translationCredentials == null
                  ? null
                  : () => _editTranslationSecret(
                      context,
                      translationCredentials!,
                    ),
            ),
          ],
          const SizedBox(height: 24),
          Text('搜索', style: Theme.of(context).textTheme.titleMedium),
          ListTile(
            key: const ValueKey('settings-global-filter'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.filter_alt_outlined),
            title: const Text('全局筛选'),
            subtitle: Text(
              controller?.settings.globalFilterText.trim().isEmpty ?? true
                  ? '设置屏蔽关键词'
                  : controller!.settings.globalFilterText,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.edit_outlined),
            onTap: controller == null
                ? null
                : () => _editGlobalFilter(context, controller!),
          ),
          const SizedBox(height: 24),
          Text('音频设置', style: Theme.of(context).textTheme.titleMedium),
          DropdownButtonFormField<String>(
            isExpanded: true,
            key: ValueKey(
              'settings-playback-quality-${controller?.settings.playbackQuality ?? 'quality'}',
            ),
            initialValue: controller?.settings.playbackQuality ?? 'quality',
            decoration: const InputDecoration(
              labelText: '音质',
              helperText: '仅在 ASMR.ONE 源提供低质量音轨时生效',
            ),
            items: const [
              DropdownMenuItem(value: 'quality', child: Text('质量优先')),
              DropdownMenuItem(value: 'data-saving', child: Text('流量优先')),
            ],
            onChanged: controller == null
                ? null
                : (value) {
                    if (value != null) controller!.setPlaybackQuality(value);
                  },
          ),
          SwitchListTile(
            key: const ValueKey('settings-smart-path'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.route_outlined),
            title: const Text('优先展开效果音目录'),
            subtitle: const Text('开启后优先选择包含效果音的路径；音频类型偏好也会决定默认路径'),
            value: controller?.settings.preferEffectsFolder ?? false,
            onChanged: controller?.setPreferEffectsFolder,
          ),
          DropdownButtonFormField<String>(
            isExpanded: true,
            key: ValueKey(
              'settings-audio-type-${controller?.settings.preferredAudioType ?? 'all'}',
            ),
            initialValue: controller?.settings.preferredAudioType ?? 'all',
            decoration: const InputDecoration(labelText: '音频类型偏好'),
            items: const [
              DropdownMenuItem(value: 'all', child: Text('不偏好')),
              DropdownMenuItem(value: 'mp3', child: Text('MP3')),
              DropdownMenuItem(value: 'flac', child: Text('FLAC')),
              DropdownMenuItem(value: 'wav', child: Text('WAV')),
              DropdownMenuItem(value: 'opus', child: Text('OPUS')),
              DropdownMenuItem(value: 'm4a', child: Text('M4A')),
              DropdownMenuItem(value: 'aac', child: Text('AAC')),
            ],
            onChanged: controller == null
                ? null
                : (value) {
                    if (value != null) controller!.setPreferredAudioType(value);
                  },
          ),
          ListTile(
            key: ValueKey(
              'settings-playback-speed-${controller?.settings.playbackSpeed ?? 1.0}',
            ),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.speed_outlined),
            title: const Text('播放速度'),
            subtitle: Text(
              '${(controller?.settings.playbackSpeed ?? 1.0).toStringAsFixed(2)}×（范围 0.50–3.00）',
            ),
            trailing: const Icon(Icons.edit_outlined),
            onTap: controller == null
                ? null
                : () => _editPlaybackSpeed(context, controller!),
          ),
          ListTile(
            key: ValueKey(
              'settings-volume-multiplier-${controller?.settings.volumeMultiplier ?? 1.0}',
            ),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.volume_up_outlined),
            title: const Text('音量倍率'),
            subtitle: Text(
              '${(controller?.settings.volumeMultiplier ?? 1.0).toStringAsFixed(1)}×（范围 1.0–8.0；过高音量可能损伤听力）',
            ),
            trailing: const Icon(Icons.edit_outlined),
            onTap: controller == null
                ? null
                : () => _editVolumeMultiplier(context, controller!),
          ),
          SwitchListTile(
            key: const ValueKey('settings-reverse-channels'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.swap_horiz_outlined),
            title: const Text('反转声道'),
            subtitle: const Text('交换左右声道输出（需要播放管线支持）'),
            value: controller?.settings.reverseChannels ?? false,
            onChanged: controller?.setReverseChannels,
          ),
          SwitchListTile(
            key: const ValueKey('settings-merge-channels'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.merge_type_outlined),
            title: const Text('合并声道'),
            subtitle: const Text('将左右声道合并为单声道（需要播放管线支持）'),
            value: controller?.settings.mergeChannels ?? false,
            onChanged: controller?.setMergeChannels,
          ),
          DropdownButtonFormField<int>(
            isExpanded: true,
            key: ValueKey(
              'settings-forward-skip-${controller?.settings.forwardSkipSeconds ?? 15}',
            ),
            initialValue: controller?.settings.forwardSkipSeconds ?? 15,
            decoration: const InputDecoration(labelText: '快进跳跃秒数'),
            items: _skipSeconds
                .map(
                  (seconds) => DropdownMenuItem(
                    value: seconds,
                    child: Text('$seconds 秒'),
                  ),
                )
                .toList(),
            onChanged: controller == null
                ? null
                : (value) {
                    if (value != null) controller!.setForwardSkipSeconds(value);
                  },
          ),
          DropdownButtonFormField<int>(
            isExpanded: true,
            key: ValueKey(
              'settings-rewind-skip-${controller?.settings.rewindSkipSeconds ?? 15}',
            ),
            initialValue: controller?.settings.rewindSkipSeconds ?? 15,
            decoration: const InputDecoration(labelText: '倒带跳跃秒数'),
            items: _skipSeconds
                .map(
                  (seconds) => DropdownMenuItem(
                    value: seconds,
                    child: Text('$seconds 秒'),
                  ),
                )
                .toList(),
            onChanged: controller == null
                ? null
                : (value) {
                    if (value != null) controller!.setRewindSkipSeconds(value);
                  },
          ),
          SwitchListTile(
            key: const ValueKey('settings-ignore-audio-focus'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.headset_off_outlined),
            title: const Text('忽略媒体音频焦点'),
            subtitle: const Text('开启后可与其他播放器同时播放；电话等系统事件仍可能影响播放'),
            value: controller?.settings.ignoreAudioFocus ?? false,
            onChanged: controller?.setIgnoreAudioFocus,
          ),
          const SizedBox(height: 24),
          Text('播放行为', style: Theme.of(context).textTheme.titleMedium),
          SwitchListTile(
            key: const ValueKey('settings-auto-next'),
            contentPadding: EdgeInsets.zero,
            title: const Text('自动播放下一首'),
            value: controller?.settings.autoNext ?? true,
            onChanged: controller?.setAutoNext,
          ),
          SwitchListTile(
            key: const ValueKey('settings-keep-screen-on'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.brightness_7_outlined),
            title: const Text('保持屏幕常亮（播放时）'),
            subtitle: const Text('仅在 Android 应用前台播放时生效'),
            value: controller?.settings.keepScreenOnWhilePlaying ?? false,
            onChanged: controller?.setKeepScreenOnWhilePlaying,
          ),
          const SizedBox(height: 24),
          Text('作品来源', style: Theme.of(context).textTheme.titleMedium),
          const ListTile(
            leading: Icon(Icons.library_music_outlined),
            title: Text('Eara'),
            subtitle: Text('浏览作品与文件目录'),
          ),
          const ListTile(
            leading: Icon(Icons.cloud_outlined),
            title: Text('ASMR.ONE'),
            subtitle: Text('公开作品流、账户与目录同步'),
          ),
          const SizedBox(height: 16),
          const Divider(),
          ExternalStorageAccessTile(),
          ListTile(
            key: const ValueKey('settings-download-manager'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.download_for_offline_outlined),
            title: const Text('下载管理'),
            subtitle: const Text('查看进度、取消任务或导出媒体文件'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const MediaDownloadsScreen(),
              ),
            ),
          ),
          if (storageManagement != null && controller != null)
            ListTile(
              key: const ValueKey('settings-storage-management'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.storage_outlined),
              title: const Text('缓存与数据库管理'),
              subtitle: const Text('调整容量、查看占用、清理缓存或压缩数据库'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => StorageManagementScreen(
                    service: storageManagement!,
                    settings: controller!,
                  ),
                ),
              ),
            )
          else
            StorageUsageTile(developerLogs: developerLogs),
          ListTile(
            key: const ValueKey('settings-developer-logs'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.terminal_outlined),
            title: const Text('开发者日志'),
            subtitle: const Text('查看应用运行记录与错误'),
            trailing: const Icon(Icons.chevron_right),
            onTap: developerLogs == null
                ? null
                : () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => DeveloperLogsScreen(logs: developerLogs!),
                    ),
                  ),
          ),
          const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.info_outline),
            title: Text('ASMR 播放器'),
            subtitle: Text('本地收藏与在线收听'),
          ),
        ],
      ),
    );
  }

  Future<void> _editTranslationText(
    BuildContext context, {
    required String title,
    required String initialValue,
    required String hintText,
    required Future<void> Function(String value) onSave,
  }) async {
    final text = TextEditingController(text: initialValue);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          key: ValueKey('translation-setting-editor-$title'),
          controller: text,
          decoration: InputDecoration(hintText: hintText),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, text.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    text.dispose();
    if (result != null) await onSave(result);
  }

  Future<void> _editTranslationSecret(
    BuildContext context,
    TranslationCredentialStore credentials,
  ) async {
    final text = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('大模型 API 密钥'),
        content: TextField(
          key: const ValueKey('translation-llm-secret-editor'),
          controller: text,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(hintText: '留空并保存可删除已保存的密钥'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, text.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    text.dispose();
    if (result == null) return;
    await credentials.saveLlmApiKey(result);
  }

  Future<void> _editGlobalFilter(
    BuildContext context,
    AppSettingsController settings,
  ) async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) =>
          _GlobalFilterDialog(initialValue: settings.settings.globalFilterText),
    );
    if (result != null) await settings.setGlobalFilterText(result);
  }

  Future<void> _editPlaybackSpeed(
    BuildContext context,
    AppSettingsController settings,
  ) async {
    final value = await _editDecimalSetting(
      context,
      title: '播放速度',
      initialValue: settings.settings.playbackSpeed,
      min: 0.5,
      max: 3.0,
      decimals: 2,
      helperText: '可填写 0.50–3.00 之间的数值。',
    );
    if (value != null) await settings.setPlaybackSpeed(value);
  }

  Future<void> _editVolumeMultiplier(
    BuildContext context,
    AppSettingsController settings,
  ) async {
    final value = await _editDecimalSetting(
      context,
      title: '音量倍率',
      initialValue: settings.settings.volumeMultiplier,
      min: 1.0,
      max: 8.0,
      decimals: 1,
      helperText: '可填写 1.0–8.0 之间的数值；过高音量可能损伤听力。',
    );
    if (value != null) await settings.setVolumeMultiplier(value);
  }

  Future<double?> _editDecimalSetting(
    BuildContext context, {
    required String title,
    required double initialValue,
    required double min,
    required double max,
    required int decimals,
    required String helperText,
  }) => showDialog<double>(
    context: context,
    builder: (_) => _DecimalSettingDialog(
      title: title,
      initialValue: initialValue,
      min: min,
      max: max,
      decimals: decimals,
      helperText: helperText,
    ),
  );

  Future<void> _openCardMetadataSettings(
    BuildContext context,
    AppSettingsController settings,
  ) async {
    var order = List<CardTagCategory>.of(settings.settings.cardTagOrder);
    var visible = Set<CardTagCategory>.of(settings.settings.visibleCardTags);
    var minCardWidth = settings.settings.cardMinWidth.toDouble();
    var minLandscapeCardWidth = settings.settings.cardMinWidthLandscape
        .toDouble();
    var colorCardsByAge = settings.settings.colorCardsByAge;
    final colorKeys = Map<CardTagCategory, String>.of(
      settings.settings.cardTagColors,
    );
    final valueColors = Map<String, String>.of(
      settings.settings.cardValueColors,
    );
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.78,
            child: Column(
              children: [
                Flexible(
                  flex: 2,
                  child: SingleChildScrollView(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '卡片信息显示与排序',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '开关控制显示；拖动右侧把手调整标签顺序。',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 8),
                          SwitchListTile(
                            key: const ValueKey('settings-color-cards-by-age'),
                            contentPadding: EdgeInsets.zero,
                            title: const Text('按年龄分级着色卡片背景'),
                            subtitle: const Text('全年龄用主题辅助色，成人向用主题警示色'),
                            value: colorCardsByAge,
                            onChanged: (value) => setSheetState(() {
                              colorCardsByAge = value;
                            }),
                          ),
                          Row(
                            children: [
                              const Expanded(child: Text('竖屏卡片最小宽度')),
                              Text('${minCardWidth.round()} dp'),
                            ],
                          ),
                          Slider(
                            key: const ValueKey('settings-card-min-width'),
                            min: 100,
                            max: 250,
                            divisions: 30,
                            label: '${minCardWidth.round()} dp',
                            value: minCardWidth,
                            onChanged: (value) => setSheetState(() {
                              minCardWidth = value;
                            }),
                          ),
                          Row(
                            children: [
                              const Expanded(child: Text('横屏卡片最小宽度')),
                              Text('${minLandscapeCardWidth.round()} dp'),
                            ],
                          ),
                          Slider(
                            key: const ValueKey(
                              'settings-card-min-width-landscape',
                            ),
                            min: 150,
                            max: 500,
                            divisions: 35,
                            label: '${minLandscapeCardWidth.round()} dp',
                            value: minLandscapeCardWidth,
                            onChanged: (value) => setSheetState(() {
                              minLandscapeCardWidth = value;
                            }),
                          ),
                          const SizedBox(height: 4),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton.icon(
                              key: const ValueKey(
                                'settings-add-special-tag-color',
                              ),
                              onPressed: () async {
                                final label = await _askForSpecialTag(context);
                                if (label == null || label.isEmpty) return;
                                setSheetState(() {
                                  valueColors.putIfAbsent(
                                    label,
                                    () => 'primary',
                                  );
                                });
                              },
                              icon: const Icon(Icons.add),
                              label: const Text('添加特殊标签颜色'),
                            ),
                          ),
                          for (final entry
                              in valueColors.entries.toList()
                                ..sort((a, b) => a.key.compareTo(b.key)))
                            ListTile(
                              key: ValueKey('special-tag-color-${entry.key}'),
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                entry.key,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: SizedBox(
                                width: 176,
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: DropdownButton<String>(
                                        key: ValueKey(
                                          'special-tag-role-${entry.key}',
                                        ),
                                        isExpanded: true,
                                        value: entry.value,
                                        items: const [
                                          DropdownMenuItem(
                                            value: 'primary',
                                            child: Text('主色'),
                                          ),
                                          DropdownMenuItem(
                                            value: 'secondary',
                                            child: Text('辅助色'),
                                          ),
                                          DropdownMenuItem(
                                            value: 'tertiary',
                                            child: Text('第三色'),
                                          ),
                                          DropdownMenuItem(
                                            value: 'error',
                                            child: Text('警示色'),
                                          ),
                                        ],
                                        onChanged: (value) {
                                          if (value == null) return;
                                          setSheetState(
                                            () =>
                                                valueColors[entry.key] = value,
                                          );
                                        },
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: '删除颜色规则',
                                      onPressed: () => setSheetState(
                                        () => valueColors.remove(entry.key),
                                      ),
                                      icon: const Icon(Icons.delete_outline),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: ReorderableListView.builder(
                    buildDefaultDragHandles: false,
                    itemCount: order.length,
                    onReorderItem: (oldIndex, newIndex) {
                      setSheetState(() {
                        final item = order.removeAt(oldIndex);
                        order.insert(newIndex, item);
                      });
                    },
                    itemBuilder: (context, index) {
                      final category = order[index];
                      return ListTile(
                        key: ValueKey('card-tag-${category.key}'),
                        title: Text(category.label),
                        subtitle: DropdownButton<String>(
                          key: ValueKey('card-tag-color-${category.key}'),
                          isExpanded: true,
                          value: colorKeys[category] ?? 'system',
                          items: const [
                            DropdownMenuItem(
                              value: 'system',
                              child: Text('跟随动态颜色'),
                            ),
                            DropdownMenuItem(
                              value: 'primary',
                              child: Text('主色'),
                            ),
                            DropdownMenuItem(
                              value: 'secondary',
                              child: Text('辅助色'),
                            ),
                            DropdownMenuItem(
                              value: 'tertiary',
                              child: Text('第三色'),
                            ),
                            DropdownMenuItem(
                              value: 'error',
                              child: Text('警示色'),
                            ),
                          ],
                          onChanged: (value) => setSheetState(() {
                            if (value == null || value == 'system') {
                              colorKeys.remove(category);
                            } else {
                              colorKeys[category] = value;
                            }
                          }),
                        ),
                        leading: Switch(
                          key: ValueKey('card-tag-switch-${category.key}'),
                          value: visible.contains(category),
                          onChanged: (value) => setSheetState(() {
                            if (value) {
                              visible.add(category);
                            } else {
                              visible.remove(category);
                            }
                          }),
                        ),
                        trailing: ReorderableDragStartListener(
                          index: index,
                          child: const Icon(Icons.drag_handle),
                        ),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  child: Row(
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        child: const Text('取消'),
                      ),
                      const Spacer(),
                      FilledButton(
                        key: const ValueKey('settings-card-metadata-save'),
                        onPressed: () async {
                          await settings.setCardTagOrder(order);
                          await settings.setVisibleCardTags(visible);
                          await settings.setCardTagColors(colorKeys);
                          await settings.setCardValueColors(valueColors);
                          await settings.setCardMinWidth(minCardWidth.round());
                          await settings.setCardMinWidthLandscape(
                            minLandscapeCardWidth.round(),
                          );
                          await settings.setColorCardsByAge(colorCardsByAge);
                          if (sheetContext.mounted) {
                            Navigator.pop(sheetContext);
                          }
                        },
                        child: const Text('保存'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<String?> _askForSpecialTag(BuildContext context) async {
    final text = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('添加特殊标签颜色'),
        content: TextField(
          controller: text,
          decoration: const InputDecoration(
            labelText: '标签文字',
            hintText: '例如：ASMR',
          ),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, text.text.trim()),
            child: const Text('添加'),
          ),
        ],
      ),
    );
    text.dispose();
    return result;
  }
}

class _PriceTagSchemeCard extends StatelessWidget {
  const _PriceTagSchemeCard({required this.scheme, required this.enabled});

  final PriceTagColorScheme scheme;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Card(
    key: ValueKey('settings-price-tag-scheme-${scheme.key}'),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        RadioListTile<PriceTagColorScheme>(
          value: scheme,
          title: Text(scheme.label),
          enabled: enabled,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          child: Row(
            children: [
              for (final price in const [330, 1100, 2200]) ...[
                if (price > 330) const SizedBox(width: 8),
                Expanded(
                  child: _PriceTagPreview(price: price, scheme: scheme),
                ),
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

class _PriceTagPreview extends StatelessWidget {
  const _PriceTagPreview({required this.price, required this.scheme});

  final int price;
  final PriceTagColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final palette = priceTagPaletteFor(price, colors.onSurface, scheme: scheme);
    final background = palette.background.withValues(alpha: 0.84);
    return Container(
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 3),
      decoration: BoxDecoration(
        color: background,
        border: Border.all(color: priceTagBorderColor(palette.background)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '¥${price.toString()}',
        maxLines: 1,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: palette.foreground),
      ),
    );
  }
}

class _ImageOcrSettingsTile extends StatefulWidget {
  const _ImageOcrSettingsTile({required this.service});

  final ImageOcrService service;

  @override
  State<_ImageOcrSettingsTile> createState() => _ImageOcrSettingsTileState();
}

class _ImageOcrSettingsTileState extends State<_ImageOcrSettingsTile> {
  late Future<ImageOcrStatus> _status = widget.service.status();
  bool _downloading = false;

  void _refresh() {
    setState(() => _status = widget.service.status());
  }

  Future<void> _download() async {
    if (_downloading) return;
    setState(() => _downloading = true);
    try {
      await widget.service.download();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('日文图片 OCR 模型已下载')));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('离线 OCR 模型下载失败，请检查网络后重试')));
    } finally {
      if (mounted) {
        setState(() {
          _downloading = false;
          _status = widget.service.status();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<ImageOcrStatus>(
    future: _status,
    builder: (context, snapshot) {
      final status = snapshot.data;
      final isChecking = snapshot.connectionState != ConnectionState.done;
      final canDownload =
          !_downloading &&
          !isChecking &&
          snapshot.hasData &&
          status!.supported &&
          !status.available;
      final subtitle = isChecking
          ? '正在检查模型状态…'
          : snapshot.hasError
          ? '无法检查状态，点击重试'
          : !status!.supported
          ? '当前设备不支持'
          : status.available
          ? '模型已就绪，可在图片浏览器中翻译日文文字'
          : '离线模型约 150 MiB；仅在手动下载时获取';
      return ListTile(
        key: const ValueKey('settings-image-ocr'),
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.document_scanner_outlined),
        title: const Text('日文图片 OCR 模型'),
        subtitle: Text(subtitle),
        trailing: _downloading
            ? const SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : isChecking
            ? const Icon(Icons.downloading_outlined)
            : status?.available == true
            ? const Icon(Icons.check_circle_outline)
            : canDownload
            ? IconButton(
                tooltip: '下载 OCR 模型',
                onPressed: _download,
                icon: const Icon(Icons.download_for_offline_outlined),
              )
            : const Icon(Icons.error_outline),
        onTap: snapshot.hasError ? _refresh : null,
      );
    },
  );
}

class _SettingsListenable extends ChangeNotifier {
  static final instance = _SettingsListenable();
}

class _GlobalFilterDialog extends StatefulWidget {
  const _GlobalFilterDialog({required this.initialValue});

  final String initialValue;

  @override
  State<_GlobalFilterDialog> createState() => _GlobalFilterDialogState();
}

class _GlobalFilterDialogState extends State<_GlobalFilterDialog> {
  late final TextEditingController _textController = TextEditingController(
    text: widget.initialValue,
  );

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('全局筛选'),
    content: SizedBox(
      width: 440,
      child: TextField(
        key: const ValueKey('settings-global-filter-editor'),
        controller: _textController,
        minLines: 3,
        maxLines: 8,
        decoration: const InputDecoration(
          hintText: r'例如：$-c:社团名$ $-t:标签$',
          helperText: '多个词同时匹配；留空可清除筛选。',
          border: OutlineInputBorder(),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, ''),
        child: const Text('清除'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _textController.text.trim()),
        child: const Text('保存'),
      ),
    ],
  );
}

class _DecimalSettingDialog extends StatefulWidget {
  const _DecimalSettingDialog({
    required this.title,
    required this.initialValue,
    required this.min,
    required this.max,
    required this.decimals,
    required this.helperText,
  });

  final String title;
  final double initialValue;
  final double min;
  final double max;
  final int decimals;
  final String helperText;

  @override
  State<_DecimalSettingDialog> createState() => _DecimalSettingDialogState();
}

class _DecimalSettingDialogState extends State<_DecimalSettingDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue.toStringAsFixed(widget.decimals),
  );
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final value = double.tryParse(_controller.text.trim().replaceAll(',', '.'));
    if (value == null || !value.isFinite) {
      setState(() => _errorText = '请输入有效数字');
      return;
    }
    if (value < widget.min || value > widget.max) {
      setState(
        () => _errorText =
            '请输入 ${widget.min.toStringAsFixed(widget.decimals)}–'
            '${widget.max.toStringAsFixed(widget.decimals)} 之间的数值',
      );
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: '数值',
        helperText: widget.helperText,
        errorText: _errorText,
      ),
      onSubmitted: (_) => _save(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _save, child: const Text('保存')),
    ],
  );
}

const _skipSeconds = [5, 10, 15, 30, 45, 60];
