import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';
import 'package:musly/l10n/app_localizations.dart';
import 'package:musly/models/music_folder.dart';
import 'package:musly/models/server_config.dart';
import 'package:musly/providers/auth_provider.dart';
import 'package:musly/providers/player_provider.dart';
import 'package:musly/providers/library_provider.dart';
import 'package:musly/services/jukebox_service.dart';
import 'package:musly/services/subsonic_service.dart';
import 'package:musly/theme/app_theme.dart';
import 'package:musly/screens/media/jukebox_screen.dart';
import 'package:musly/screens/auth/add_server_screen.dart';
import 'package:musly/widgets/settings/settings_section_card.dart';
import 'package:musly/widgets/settings/settings_icon_badge.dart';
import 'package:musly/widgets/modals/server_switcher_sheet.dart';
import 'package:musly/utils/context_extensions.dart';

class SettingsServerTab extends StatefulWidget {
  const SettingsServerTab({super.key});

  @override
  State<SettingsServerTab> createState() => _SettingsServerTabState();
}

class _SettingsServerTabState extends State<SettingsServerTab> {
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final authProvider = Provider.of<AuthProvider>(context);
    final currentConfig = authProvider.config;

    final isYoutube = currentConfig?.isYoutube == true ||
        Provider.of<SubsonicService>(context, listen: false).isYoutube;

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 16),
      children: [
        _buildSavedServersSection(context, authProvider, currentConfig),
        if (!isYoutube) ...[
          const SizedBox(height: 24),
          SettingsSectionCard(
            title: l10n.sectionMusicFolders,
            children: [_buildMusicFoldersButton()],
          ),
        ],
        if (currentConfig != null &&
            !isYoutube &&
            !currentConfig.isJellyfin) ...[
          const SizedBox(height: 24),
          SettingsSectionCard(
            title: l10n.sectionJukebox,
            children: [_buildJukeboxSection()],
          ),
        ],
        const SizedBox(height: 24),
        SettingsSectionCard(
          title: l10n.sectionAccount,
          children: [_buildLogoutButton()],
        ),
        const SizedBox(height: 40),
      ],
    );
  }

  /// Zustand der Verbindung, steht neben dem Namen des verbundenen Servers.
  Widget _buildStatusBadge(AuthProvider authProvider) {
    final l10n = AppLocalizations.of(context)!;
    final (String text, Color color) = switch (authProvider.state) {
      AuthState.authenticated => (
          l10n.serverStatusConnected,
          const Color(0xFF34C759)
        ),
      AuthState.authenticating => (l10n.serverStatusConnecting, Colors.orange),
      _ => (l10n.serverStatusOffline, Colors.orange),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(CupertinoIcons.circle_fill, size: 6, color: color),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.bold,
              color: color,
              letterSpacing: 0.3,
            ),
          ),
        ],
      ),
    );
  }

  void _editServer(ServerConfig profile, {required bool isActive}) {
    _open(AddServerScreen(editProfile: profile, editIsActive: isActive));
  }

  /// 1.28.1: Die Einstellungen liegen als Vollbild über der Navigationsleiste.
  /// NavigationHelper.push würde die Seite darunter öffnen.
  void _open(Widget page) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  Widget _buildSavedServersSection(
    BuildContext context,
    AuthProvider authProvider,
    ServerConfig? currentConfig,
  ) {
    final isDark = context.isDark;
    final l10n = AppLocalizations.of(context)!;

    return FutureBuilder<List<ServerConfig>>(
      future: authProvider.getSavedProfiles(),
      builder: (context, snapshot) {
        var profiles = snapshot.data ?? [];
        if (currentConfig != null &&
            !profiles.any((p) => p.isSameAccount(currentConfig))) {
          profiles = [currentConfig, ...profiles];
        }
        // 1.28.0: Der verbundene Server steht nur noch hier in der Liste.
        var activeIndex =
            profiles.indexWhere((p) => p.isSameProfile(currentConfig));
        if (activeIndex < 0) {
          activeIndex =
              profiles.indexWhere((p) => p.isSameAccount(currentConfig));
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    l10n.savedServersSection,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isDark
                          ? AppTheme.darkSecondaryText
                          : AppTheme.lightSecondaryText,
                      letterSpacing: 0.5,
                    ),
                  ),
                  InkWell(
                    onTap: () => ServerSwitcherSheet.show(context),
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      child: Text(
                        l10n.manage,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: isDark ? AppTheme.darkSurface : Colors.white,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: isDark
                      ? Colors.white10
                      : Colors.black.withValues(alpha: 0.05),
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Column(
                  children: [
                    ...profiles.indexed.map((entry) {
                      final (index, profile) = entry;
                      final isActive = index == activeIndex;
                      // Der aktive Stand ist neuer als das Profil.
                      final shown = isActive ? currentConfig! : profile;
                      final canEdit = !profile.isYoutube && !profile.isLocal;
                      final details = [
                        if (canEdit) shown.username,
                        if (shown.lanUrl?.isNotEmpty == true)
                          'LAN: ${shown.lanUrl}',
                        if (canEdit && shown.serverVersion?.isNotEmpty == true)
                          'v${shown.serverVersion}',
                        if (shown.hasTagEditor)
                          'Tag-Editor: ${Uri.tryParse(shown.normalizedTagEditorUrl!)?.host ?? shown.tagEditorUrl}',
                      ].join(' · ');
                      final subtitleStyle = TextStyle(
                        fontSize: 12,
                        color: isDark
                            ? AppTheme.darkSecondaryText
                            : AppTheme.lightSecondaryText,
                      );

                      final (
                        IconData pIcon,
                        List<Color> pGradient
                      ) = profile.isYoutube
                          ? (
                              CupertinoIcons.play_rectangle_fill,
                              const [Color(0xFFFF3B30), Color(0xFFFF453A)]
                            )
                          : profile.isJellyfin
                              ? (
                                  CupertinoIcons.tv_fill,
                                  const [Color(0xFF00A4DC), Color(0xFF0077A3)]
                                )
                              : (
                                  CupertinoIcons.music_note_2,
                                  const [Color(0xFF6366F1), Color(0xFF8B5CF6)]
                                );

                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 2),
                            leading: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(colors: pGradient),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Icon(pIcon, color: Colors.white, size: 18),
                            ),
                            title: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    shown.displayServerName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: isActive
                                          ? FontWeight.bold
                                          : FontWeight.w500,
                                    ),
                                  ),
                                ),
                                if (isActive) ...[
                                  const SizedBox(width: 6),
                                  _buildStatusBadge(authProvider),
                                ],
                              ],
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(shown.displayUrl, style: subtitleStyle),
                                if (details.isNotEmpty)
                                  Text(details, style: subtitleStyle),
                              ],
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (!isActive)
                                  Icon(
                                    CupertinoIcons.arrow_2_squarepath,
                                    size: 16,
                                    color: isDark
                                        ? Colors.white38
                                        : Colors.black38,
                                  ),
                                if (canEdit)
                                  IconButton(
                                    tooltip: 'Bearbeiten',
                                    icon: const Icon(CupertinoIcons.pencil,
                                        size: 20),
                                    color: isDark
                                        ? Colors.white70
                                        : Colors.black54,
                                    onPressed: () => _editServer(profile,
                                        isActive: isActive),
                                  ),
                              ],
                            ),
                            onTap: isActive
                                ? (canEdit
                                    ? () => _editServer(profile, isActive: true)
                                    : null)
                                : () async {
                                    final playerProvider =
                                        Provider.of<PlayerProvider>(context,
                                            listen: false);
                                    final libraryProvider =
                                        Provider.of<LibraryProvider>(context,
                                            listen: false);
                                    await playerProvider.stop();
                                    await authProvider.switchProfile(profile);
                                    await libraryProvider.refresh();
                                  },
                          ),
                          if (index != profiles.length - 1)
                            Divider(
                                height: 1,
                                color: isDark
                                    ? AppTheme.darkDivider
                                    : AppTheme.lightDivider),
                        ],
                      );
                    }),
                    Divider(
                        height: 1,
                        color: isDark
                            ? AppTheme.darkDivider
                            : AppTheme.lightDivider),
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 2),
                      leading: Icon(
                        CupertinoIcons.plus_circle_fill,
                        color: Theme.of(context).colorScheme.primary,
                        size: 24,
                      ),
                      title: Text(
                        l10n.addServerOrService,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                      ),
                      trailing:
                          const Icon(CupertinoIcons.chevron_right, size: 14),
                      onTap: () => _open(const AddServerScreen()),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildMusicFoldersButton() {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF5856D6), Color(0xFF7B68EE)],
          ),
          borderRadius: BorderRadius.circular(6),
        ),
        child: const Icon(CupertinoIcons.folder, color: Colors.white, size: 18),
      ),
      title: Text(
        AppLocalizations.of(context)!.musicFolders,
        style: const TextStyle(fontSize: 16),
      ),
      trailing: Icon(
        CupertinoIcons.chevron_right,
        size: 16,
        color: context.isDark
            ? AppTheme.darkSecondaryText
            : AppTheme.lightSecondaryText,
      ),
      onTap: _showMusicFoldersDialog,
    );
  }

  void _showMusicFoldersDialog() async {
    final subsonicService = Provider.of<SubsonicService>(
      context,
      listen: false,
    );
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final folders = await subsonicService.getMusicFolders();

    if (!mounted) return;

    final currentSelection = Set<String>.from(
      authProvider.config?.selectedMusicFolderIds ?? [],
    );

    await showDialog(
      context: context,
      builder: (context) => _MusicFoldersDialog(
        folders: folders,
        initialSelection: currentSelection,
        onSave: (selected) async {
          await authProvider.updateSelectedMusicFolderIds(selected.toList());
        },
      ),
    );
  }

  Widget _buildJukeboxSection() {
    final l10n = AppLocalizations.of(context)!;
    return Consumer<JukeboxService>(
      builder: (context, jukebox, _) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 4,
            ),
            secondary: SettingsIconBadge(
              gradientColors: const [Color(0xFFFF9500), Color(0xFFFF6000)],
              icon: CupertinoIcons.speaker_2,
            ),
            title: Text(l10n.jukeboxMode, style: const TextStyle(fontSize: 16)),
            subtitle: Text(
              l10n.jukeboxModeSubtitle,
              style: TextStyle(
                fontSize: 13,
                color: context.isDark
                    ? AppTheme.darkSecondaryText
                    : AppTheme.lightSecondaryText,
              ),
            ),
            value: jukebox.enabled,
            activeThumbColor: Theme.of(context).colorScheme.primary,
            onChanged: (v) => jukebox.setEnabled(v),
          ),
          if (jukebox.enabled) ...[
            Padding(
              padding: const EdgeInsets.only(left: 56),
              child: Container(
                height: 0.5,
                color: context.isDark
                    ? AppTheme.darkDivider
                    : AppTheme.lightDivider,
              ),
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              leading: const SizedBox(width: 32),
              title: Text(
                l10n.openJukeboxController,
                style: const TextStyle(fontSize: 16),
              ),
              trailing: Icon(
                CupertinoIcons.chevron_right,
                size: 16,
                color: context.isDark
                    ? AppTheme.darkSecondaryText
                    : AppTheme.lightSecondaryText,
              ),
              onTap: () =>
                  _open(const JukeboxScreen()),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLogoutButton() {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: SettingsIconBadge(
        gradientColors: const [Color(0xFFFF3B30), Color(0xFFFF453A)],
        icon: CupertinoIcons.square_arrow_right,
      ),
      title: Text(
        AppLocalizations.of(context)!.logout,
        style: const TextStyle(fontSize: 16, color: Color(0xFFFF3B30)),
      ),
      onTap: () {
        final playerProvider =
            Provider.of<PlayerProvider>(context, listen: false);
        final authProvider = Provider.of<AuthProvider>(context, listen: false);
        showDialog(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(AppLocalizations.of(context)!.logout),
            content: Text(AppLocalizations.of(context)!.logoutConfirmation),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(AppLocalizations.of(context)!.cancel),
              ),
              TextButton(
                onPressed: () {
                  Navigator.pop(dialogContext);
                  playerProvider.stop();
                  authProvider.logout();
                },
                child: Text(
                  AppLocalizations.of(context)!.logout,
                  style: const TextStyle(color: Color(0xFFFF3B30)),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MusicFoldersDialog extends StatefulWidget {
  final List<MusicFolder> folders;
  final Set<String> initialSelection;
  final Future<void> Function(Set<String> selected) onSave;

  const _MusicFoldersDialog({
    required this.folders,
    required this.initialSelection,
    required this.onSave,
  });

  @override
  State<_MusicFoldersDialog> createState() => _MusicFoldersDialogState();
}

class _MusicFoldersDialogState extends State<_MusicFoldersDialog> {
  late Set<String> _selected;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _selected = Set.from(widget.initialSelection);
  }

  bool _isFolderEnabled(MusicFolder folder) {
    return _selected.isEmpty || _selected.contains(folder.id);
  }

  void _toggle(MusicFolder folder) {
    setState(() {
      if (_selected.isEmpty) {
        _selected = widget.folders
            .map((f) => f.id)
            .where((id) => id != folder.id)
            .toSet();
      } else if (_selected.contains(folder.id)) {
        _selected.remove(folder.id);

        if (_selected.isEmpty) _selected = {};
      } else {
        _selected.add(folder.id);

        if (_selected.length == widget.folders.length) _selected = {};
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return AlertDialog(
      title: Text(l10n.musicFolders),
      content: widget.folders.isEmpty
          ? Text(l10n.noMusicFolders)
          : SizedBox(
              width: double.maxFinite,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.musicFoldersHint,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  ...widget.folders.map(
                    (folder) => CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      secondary: const Icon(CupertinoIcons.folder),
                      title: Text(folder.name),
                      value: _isFolderEnabled(folder),
                      onChanged: (v) => _toggle(folder),
                    ),
                  ),
                ],
              ),
            ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        TextButton(
          onPressed: _saving
              ? null
              : () async {
                  setState(() => _saving = true);
                  await widget.onSave(_selected);
                  if (context.mounted) Navigator.pop(context);
                },
          child: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(l10n.save),
        ),
      ],
    );
  }
}
