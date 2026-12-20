import 'package:material_ui/material_ui.dart';

import '../../data/local/local_subtitle_library.dart';
import '../../domain/card_tag_category.dart';
import '../account/asmr_one_account_controller.dart';
import '../account/asmr_one_account_screen.dart';
import 'subtitle_archive_picker.dart';
import 'app_settings_controller.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    this.account,
    required this.defaultDiscoverySource,
    this.controller,
    this.subtitleLibrary,
  });

  final AsmrOneAccountController? account;
  final String defaultDiscoverySource;
  final AppSettingsController? controller;
  final LocalSubtitleLibrary? subtitleLibrary;

  @override
  Widget build(BuildContext context) {
    final listenables = <Listenable>[
      if (controller != null) controller!,
      if (account != null) account!,
    ];
    return AnimatedBuilder(
      animation: listenables.isEmpty
          ? _SettingsListenable.instance
          : Listenable.merge(listenables),
      builder: (context, _) => ListView(
        key: const ValueKey('settings-list'),
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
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
                      isScrollControlled: true,
                      builder: (_) =>
                          AsmrOneAccountScreen(controller: account!),
                    ),
            ),
          ),
          const SizedBox(height: 24),
          Text('发现与外观', style: Theme.of(context).textTheme.titleMedium),
          DropdownButtonFormField<String>(
            key: ValueKey(
              'settings-default-source-${controller?.settings.defaultSource ?? defaultDiscoverySource}',
            ),
            initialValue:
                controller?.settings.defaultSource ?? defaultDiscoverySource,
            decoration: const InputDecoration(labelText: '默认数据源'),
            items: const [
              DropdownMenuItem(value: 'eara', child: Text('Eara')),
              DropdownMenuItem(value: 'asmr-one', child: Text('ASMR.ONE')),
            ],
            onChanged: controller == null
                ? null
                : (v) {
                    if (v != null) controller!.setDefaultSource(v);
                  },
          ),
          DropdownButtonFormField<String>(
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
            key: const ValueKey('settings-list-layout'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.view_agenda_outlined),
            title: const Text('列表式作品卡片'),
            subtitle: const Text('关闭时使用网格卡片；首页和收藏共用此设置'),
            value: controller?.settings.useListLayout ?? false,
            onChanged: controller == null ? null : controller!.setUseListLayout,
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
              onChanged: controller == null
                  ? null
                  : controller!.setDefaultCloudPlaylistId,
            ),
          ] else
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.playlist_add_outlined),
              title: Text('默认云端播放列表'),
              subtitle: Text('登录 ASMR.ONE 后选择默认歌单'),
            ),
          DropdownButtonFormField<String>(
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
          Text('播放行为', style: Theme.of(context).textTheme.titleMedium),
          DropdownButtonFormField<String>(
            key: ValueKey(
              'settings-playback-quality-${controller?.settings.playbackQuality ?? 'quality'}',
            ),
            initialValue: controller?.settings.playbackQuality ?? 'quality',
            decoration: const InputDecoration(labelText: '音质'),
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
          DropdownButtonFormField<String>(
            key: ValueKey(
              'settings-player-style-${controller?.settings.playerStyle ?? 'new'}',
            ),
            initialValue: controller?.settings.playerStyle ?? 'new',
            decoration: const InputDecoration(labelText: '播放器样式'),
            items: const [
              DropdownMenuItem(value: 'new', child: Text('新版')),
              DropdownMenuItem(value: 'compact', child: Text('精简')),
            ],
            onChanged: controller == null
                ? null
                : (value) {
                    if (value != null) controller!.setPlayerStyle(value);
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
          SwitchListTile(
            key: const ValueKey('settings-burn-in-protection'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.brightness_2_outlined),
            title: const Text('启动防烧屏'),
            subtitle: const Text('播放时 1 分钟无操作后显示黑色遮罩，触摸屏幕可恢复'),
            value: controller?.settings.burnInProtection ?? false,
            onChanged: controller?.setBurnInProtection,
          ),
          SwitchListTile(
            key: const ValueKey('settings-auto-next'),
            title: const Text('自动播放下一首'),
            value: controller?.settings.autoNext ?? true,
            onChanged: controller == null ? null : controller!.setAutoNext,
          ),
          DropdownButtonFormField<int>(
            key: ValueKey(
              'settings-forward-skip-${controller?.settings.forwardSkipSeconds ?? 30}',
            ),
            initialValue: controller?.settings.forwardSkipSeconds ?? 30,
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
            key: ValueKey(
              'settings-rewind-skip-${controller?.settings.rewindSkipSeconds ?? 5}',
            ),
            initialValue: controller?.settings.rewindSkipSeconds ?? 5,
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
            key: const ValueKey('settings-keep-screen-on'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.brightness_7_outlined),
            title: const Text('保持屏幕常亮（播放时）'),
            subtitle: const Text('仅在 Android 应用前台播放时生效'),
            value: controller?.settings.keepScreenOnWhilePlaying ?? false,
            onChanged: controller?.setKeepScreenOnWhilePlaying,
          ),
          const SizedBox(height: 24),
          Text('字幕', style: Theme.of(context).textTheme.titleMedium),
          SwitchListTile(
            key: const ValueKey('settings-show-subtitles'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.subtitles_outlined),
            title: const Text('启用字幕'),
            subtitle: const Text('播放时自动加载作品关联的字幕或台词'),
            value: controller?.settings.showSubtitles ?? false,
            onChanged: controller?.setShowSubtitles,
          ),
          SwitchListTile(
            key: const ValueKey('settings-subtitle-search'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.manage_search_outlined),
            title: const Text('搜索字幕内容'),
            subtitle: const Text('搜索已导入字幕包的正文'),
            value: controller?.settings.subtitleBodySearchEnabled ?? false,
            onChanged: controller?.setSubtitleBodySearchEnabled,
          ),
          Card(
            child: ListTile(
              key: const ValueKey('settings-import-subtitles'),
              leading: const Icon(Icons.archive_outlined),
              title: const Text('本地字幕包'),
              subtitle: const Text('导入 ZIP 字幕包，用于正文搜索和播放自动加载'),
              trailing: const Icon(Icons.upload_file_outlined),
              onTap: subtitleLibrary == null
                  ? null
                  : () => _importSubtitleArchive(context, subtitleLibrary!),
            ),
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

  Future<void> _importSubtitleArchive(
    BuildContext context,
    LocalSubtitleLibrary library,
  ) async {
    try {
      final selected = await pickSubtitleArchive();
      if (selected == null) return;
      final count = await library.importZip(
        selected.bytes,
        archiveName: selected.name,
      );
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已从 ${selected.name} 导入 $count 个字幕文件')),
      );
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('字幕导入失败：$error')));
    }
  }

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
          autofocus: true,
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

const _skipSeconds = [5, 10, 15, 30, 45, 60];
