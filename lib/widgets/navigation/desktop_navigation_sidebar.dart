import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:musly/l10n/app_localizations.dart';
import 'package:musly/providers/auth_provider.dart';
import 'package:musly/providers/library_provider.dart';
import 'package:musly/services/subsonic_service.dart';
import 'package:musly/models/playlist.dart';
import 'package:musly/screens/detail/playlist_screen.dart';
import 'package:musly/screens/media/all_songs_screen.dart';
import 'package:musly/screens/media/playlists_screen.dart';
import 'package:musly/screens/media/radio_screen.dart';
import 'package:musly/utils/navigation_helper.dart';
import 'package:musly/widgets/common/playlist_artwork.dart';

class DesktopNavigationSidebar extends StatefulWidget {
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  const DesktopNavigationSidebar({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
  });

  @override
  State<DesktopNavigationSidebar> createState() =>
      _DesktopNavigationSidebarState();
}

class _DesktopNavigationSidebarState extends State<DesktopNavigationSidebar> {
  bool _isCollapsed = false;

  void _toggleCollapse() => setState(() => _isCollapsed = !_isCollapsed);

  void _navigateToPlaylist(Playlist playlist) => NavigationHelper.openSingle(
    'playlist_${playlist.id}',
    PlaylistScreen(playlistId: playlist.id, playlistName: playlist.name),
  );

  void _navigateToPlaylistsList() =>
      NavigationHelper.openSingle('playlists', const PlaylistsScreen());

  /// 1.40.2: dieselbe Liste wie in der Bibliothek.
  Future<void> _navigateToRecentlyAdded() async {
    final title = AppLocalizations.of(context)!.recentlyAdded;
    final library = Provider.of<LibraryProvider>(context, listen: false);
    await library.ensureLibraryLoaded();
    if (!mounted) return;
    NavigationHelper.openSingle(
      'recentlyAdded',
      AllSongsScreen(
        title: title,
        songs: library.cachedAllSongs,
        sortByRecentlyAdded: true,
      ),
    );
  }

  void _navigateToRadio() =>
      NavigationHelper.openSingle('radio', const RadioScreen());

  Future<void> _handleDisconnect() async {
    final l10n = AppLocalizations.of(context)!;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF282828),
        title: const Text('Disconnect', style: TextStyle(color: Colors.white)),
        content: const Text(
          'Are you sure you want to disconnect from this server?',
          style: TextStyle(color: Color(0xFFB3B3B3)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              l10n.cancel,
              style: const TextStyle(color: Color(0xFFB3B3B3)),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFA243C),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      final auth = Provider.of<AuthProvider>(context, listen: false);
      await auth.logout();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final width = _isCollapsed ? 72.0 : 240.0;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeInOut,
      width: width,
      decoration: const BoxDecoration(
        color: Color(0xFF000000),
        border: Border(right: BorderSide(color: Color(0xFF1A1A1A), width: 1)),
      ),
      // Beim Ein- und Ausklappen nicht stauchen, sondern abschneiden.
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: width - 1,
          maxWidth: width - 1,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1.40.1: Oben alles kompakt, der Rest der Höhe gehört den
              // Wiedergabelisten.
              _LogoRow(
                isCollapsed: _isCollapsed,
                actions: [
                  _HeaderButton(
                    icon: Icons.logout_rounded,
                    tooltip: l10n.disconnect,
                    onTap: _handleDisconnect,
                  ),
                  _HeaderButton(
                    icon: Icons.keyboard_double_arrow_left_rounded,
                    tooltip: l10n.collapse,
                    onTap: _toggleCollapse,
                  ),
                ],
              ),
              // Reihenfolge wie _screens im MainScreen; 1 ist am PC unbenutzt.
              _NavItem(
                icon: Icons.queue_music_rounded,
                activeIcon: Icons.queue_music_rounded,
                label: l10n.allSongs,
                isSelected: widget.selectedIndex == 0,
                isCollapsed: _isCollapsed,
                onTap: () => widget.onDestinationSelected(0),
              ),
              _NavItem(
                icon: Icons.library_music_outlined,
                activeIcon: Icons.library_music_rounded,
                label: l10n.library,
                isSelected: widget.selectedIndex == 2,
                isCollapsed: _isCollapsed,
                onTap: () => widget.onDestinationSelected(2),
              ),
              _NavItem(
                icon: Icons.search_rounded,
                activeIcon: Icons.search_rounded,
                label: l10n.search,
                isSelected: widget.selectedIndex == 3,
                isCollapsed: _isCollapsed,
                onTap: () => widget.onDestinationSelected(3),
              ),
              Consumer<SubsonicService>(
                builder: (context, subsonic, _) {
                  if (subsonic.isYoutube) return const SizedBox.shrink();
                  return _NavItem(
                    icon: Icons.radio_rounded,
                    activeIcon: Icons.radio_rounded,
                    label: l10n.categoryRadio,
                    isSelected: false,
                    isCollapsed: _isCollapsed,
                    onTap: _navigateToRadio,
                  );
                },
              ),
              _NavItem(
                icon: Icons.settings_outlined,
                activeIcon: Icons.settings_rounded,
                label: l10n.settings,
                isSelected: false,
                isCollapsed: _isCollapsed,
                onTap: () => NavigationHelper.openSettings(context),
              ),
              Container(
                height: 1,
                margin: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                color: const Color(0xFF1A1A1A),
              ),
              _PlaylistSection(
                isCollapsed: _isCollapsed,
                onPlaylistsTap: _navigateToPlaylistsList,
                onRecentlyAddedTap: _navigateToRecentlyAdded,
                onPlaylistTap: _navigateToPlaylist,
              ),
              if (_isCollapsed) ...[
                _NavItem(
                  icon: Icons.logout_rounded,
                  activeIcon: Icons.logout_rounded,
                  label: l10n.disconnect,
                  isSelected: false,
                  isCollapsed: true,
                  onTap: _handleDisconnect,
                ),
                _NavItem(
                  icon: Icons.keyboard_double_arrow_right_rounded,
                  activeIcon: Icons.keyboard_double_arrow_right_rounded,
                  label: l10n.expand,
                  isSelected: false,
                  isCollapsed: true,
                  onTap: _toggleCollapse,
                ),
                const SizedBox(height: 6),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Kleiner Knopf neben dem Logo.
class _HeaderButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _HeaderButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Icon(icon, size: 18, color: const Color(0xFF9CA3AF)),
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.all(6),
      constraints: const BoxConstraints(),
      hoverColor: Colors.white.withValues(alpha: 0.1),
      onPressed: onTap,
    );
  }
}

class _LogoRow extends StatelessWidget {
  final bool isCollapsed;
  final List<Widget> actions;
  const _LogoRow({required this.isCollapsed, required this.actions});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        isCollapsed ? 0 : 20,
        14,
        isCollapsed ? 0 : 12,
        10,
      ),
      child: isCollapsed
          ? Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.asset('assets/logo.png', width: 32, height: 32),
              ),
            )
          : Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Image.asset('assets/logo.png', width: 32, height: 32),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Musly',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                      letterSpacing: -0.3,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                ...actions,
              ],
            ),
    );
  }
}

class _NavItem extends StatefulWidget {
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool isSelected;
  final bool isCollapsed;
  final VoidCallback onTap;

  const _NavItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.isSelected,
    required this.isCollapsed,
    required this.onTap,
  });

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final textColor = widget.isSelected
        ? Colors.white
        : (_isHovered ? Colors.white : const Color(0xFF9CA3AF));
    final bgColor = widget.isSelected
        ? Colors.white.withValues(alpha: 0.10)
        : (_isHovered
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.transparent);

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: Tooltip(
        message: widget.isCollapsed ? widget.label : '',
        waitDuration: const Duration(milliseconds: 400),
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(6),
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          hoverColor: Colors.transparent,
          child: Container(
            height: 38,
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 1),
            padding: EdgeInsets.symmetric(
              horizontal: widget.isCollapsed ? 0 : 12,
            ),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(6),
            ),
            alignment: widget.isCollapsed
                ? Alignment.center
                : Alignment.centerLeft,
            child: widget.isCollapsed
                ? Icon(
                    widget.isSelected ? widget.activeIcon : widget.icon,
                    color: textColor,
                    size: 20,
                  )
                : Row(
                    children: [
                      Icon(
                        widget.isSelected ? widget.activeIcon : widget.icon,
                        color: textColor,
                        size: 20,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          widget.label,
                          style: TextStyle(
                            color: textColor,
                            fontSize: 14,
                            fontWeight: widget.isSelected
                                ? FontWeight.bold
                                : FontWeight.w500,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// 1.40.1: Alle Wiedergabelisten, über die ganze restliche Höhe.
class _PlaylistSection extends StatelessWidget {
  final bool isCollapsed;
  final VoidCallback onPlaylistsTap;
  final VoidCallback onRecentlyAddedTap;
  final ValueChanged<Playlist> onPlaylistTap;

  const _PlaylistSection({
    required this.isCollapsed,
    required this.onPlaylistsTap,
    required this.onRecentlyAddedTap,
    required this.onPlaylistTap,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!isCollapsed)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 12, 2),
              child: Row(
                children: [
                  // Öffnet die große Übersicht.
                  Expanded(
                    child: InkWell(
                      onTap: onPlaylistsTap,
                      borderRadius: BorderRadius.circular(6),
                      hoverColor: Colors.white.withValues(alpha: 0.05),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        child: Text(
                          l10n.playlists.toUpperCase(),
                          style: const TextStyle(
                            color: Color(0xFF9CA3AF),
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.0,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                  _HeaderButton(
                    icon: Icons.add_rounded,
                    tooltip: l10n.newPlaylist,
                    onTap: () => _showCreatePlaylist(context),
                  ),
                ],
              ),
            ),
          _NavItem(
            icon: Icons.schedule_rounded,
            activeIcon: Icons.schedule_rounded,
            label: l10n.recentlyAdded,
            isSelected: false,
            isCollapsed: isCollapsed,
            onTap: onRecentlyAddedTap,
          ),
          Expanded(
            child: Consumer<LibraryProvider>(
              builder: (context, libraryProvider, _) {
                final playlists = libraryProvider.playlists;
                if (playlists.isEmpty) return const SizedBox.shrink();
                return ListView.builder(
                  padding: EdgeInsets.only(
                    top: 2,
                    bottom: 8,
                    left: isCollapsed ? 8 : 4,
                    right: isCollapsed ? 8 : 4,
                  ),
                  itemCount: playlists.length,
                  itemBuilder: (context, index) => _PlaylistTile(
                    playlist: playlists[index],
                    isCollapsed: isCollapsed,
                    onTap: () => onPlaylistTap(playlists[index]),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showCreatePlaylist(BuildContext context) async {
    final libraryProvider = Provider.of<LibraryProvider>(
      context,
      listen: false,
    );
    final l10n = AppLocalizations.of(context)!;
    final controller = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF282828),
        title: Text(
          l10n.newPlaylist,
          style: const TextStyle(color: Colors.white),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: l10n.playlistName,
            hintStyle: const TextStyle(color: Color(0xFF6B7280)),
            filled: true,
            fillColor: const Color(0xFF383838),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: BorderSide.none,
            ),
            contentPadding: const EdgeInsets.all(12),
          ),
          onSubmitted: (_) => _doCreate(ctx, controller, libraryProvider, l10n),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              l10n.cancel,
              style: const TextStyle(color: Color(0xFFB3B3B3)),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFA243C),
              foregroundColor: Colors.white,
            ),
            onPressed: () => _doCreate(ctx, controller, libraryProvider, l10n),
            child: Text(l10n.create),
          ),
        ],
      ),
    );
    controller.dispose();
  }

  Future<void> _doCreate(
    BuildContext ctx,
    TextEditingController ctrl,
    LibraryProvider provider,
    AppLocalizations l10n,
  ) async {
    final name = ctrl.text.trim();
    if (name.isEmpty) return;
    try {
      await provider.createPlaylist(name);
      if (ctx.mounted) {
        Navigator.pop(ctx);
        ScaffoldMessenger.of(ctx).showSnackBar(
          SnackBar(
            content: Text(l10n.playlistCreated(name)),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (ctx.mounted) {
        Navigator.pop(ctx);
        ScaffoldMessenger.of(ctx).showSnackBar(
          SnackBar(
            content: Text(l10n.errorCreatingPlaylist(e)),
            behavior: SnackBarBehavior.floating,
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }
}

class _PlaylistTile extends StatefulWidget {
  final Playlist playlist;
  final bool isCollapsed;
  final VoidCallback onTap;

  const _PlaylistTile({
    required this.playlist,
    required this.isCollapsed,
    required this.onTap,
  });

  @override
  State<_PlaylistTile> createState() => _PlaylistTileState();
}

class _PlaylistTileState extends State<_PlaylistTile> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    if (widget.isCollapsed) {
      return Padding(
        key: ValueKey(widget.playlist.id),
        padding: const EdgeInsets.only(bottom: 8),
        child: Tooltip(
          message: widget.playlist.name,
          waitDuration: const Duration(milliseconds: 400),
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(4),
            hoverColor: Colors.white.withValues(alpha: 0.08),
            child: PlaylistArtwork(
              playlist: widget.playlist,
              size: 40,
              borderRadius: 4,
            ),
          ),
        ),
      );
    }

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: InkWell(
        key: ValueKey(widget.playlist.id),
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(6),
        hoverColor: Colors.white.withValues(alpha: 0.05),
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Row(
            children: [
              PlaylistArtwork(
                playlist: widget.playlist,
                size: 32,
                borderRadius: 4,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      widget.playlist.name,
                      style: TextStyle(
                        color: _isHovered
                            ? Colors.white
                            : const Color(0xFFE5E7EB),
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (widget.playlist.songCount != null)
                      Text(
                        AppLocalizations.of(context)!
                            .songsCount(widget.playlist.songCount!),
                        style: const TextStyle(
                          color: Color(0xFF6B7280),
                          fontSize: 11,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
