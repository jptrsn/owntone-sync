import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/sync_provider.dart';
import '../providers/theme_preference.dart';
import '../widgets/player_scaffold.dart';
import 'about_screen.dart';
import 'schedule_config_screen.dart';
import 'server_config_screen.dart';
import 'storage_screen.dart';

/// The destination that groups the four configuration screens (U4 build
/// item 2): the drawer no longer lists them individually, it points here.
/// This is navigation only — each destination keeps its own screen and
/// behaviour, and the mini player is docked via PlayerScaffold like every
/// other destination (invariant 16).
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  void _openRoute(BuildContext context, Widget screen) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    final chevron = const Icon(Icons.chevron_right);
    return PlayerScaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        backgroundColor: Theme.of(context).colorScheme.surface,
        foregroundColor: Theme.of(context).colorScheme.onSurface,
      ),
      body: ListView(
        children: [
          Consumer<SyncProvider>(
            builder: (context, provider, _) {
              return ListTile(
                leading: const Icon(Icons.dns),
                title: const Text('Server'),
                subtitle: Text(
                  provider.serverUrl.isEmpty
                      ? 'Not configured'
                      : provider.serverUrl,
                ),
                trailing: chevron,
                onTap: () => _openRoute(context, const ServerConfigScreen()),
              );
            },
          ),
          Consumer<SyncProvider>(
            builder: (context, provider, _) {
              return ListTile(
                leading: const Icon(Icons.folder),
                title: const Text('Storage'),
                subtitle: Text(
                  provider.hasStoragePermission
                      ? 'Folder access granted'
                      : 'No folder access',
                ),
                trailing: chevron,
                onTap: () => _openRoute(context, const StorageScreen()),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.schedule),
            title: const Text('Schedule'),
            subtitle: const Text('Background sync'),
            trailing: chevron,
            onTap: () => _openRoute(context, const ScheduleConfigScreen()),
          ),
          // B8 (issue #28): Light · Dark · Follow system. An M3 SegmentedButton
          // persisted via ThemePreference; selecting a segment flips the scheme
          // through the app shell's themeMode with no restart (the choice
          // itself survives kill/relaunch).
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Theme', style: Theme.of(context).textTheme.bodyLarge),
                const SizedBox(height: 2),
                Text(
                  'Force a scheme, or follow the system setting.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                // Consumer<...> matches the two SyncProvider rows above;
                // the picker alone rebuilds on a theme change, not the list.
                Consumer<ThemePreference>(
                  builder: (context, preference, _) => SegmentedButton<ThemeMode>(
                    key: const ValueKey('theme-mode-picker'),
                    segments: const [
                      ButtonSegment(
                        value: ThemeMode.light,
                        label: Text('Light'),
                      ),
                      ButtonSegment(
                        value: ThemeMode.dark,
                        label: Text('Dark'),
                      ),
                      ButtonSegment(
                        value: ThemeMode.system,
                        label: Text('System'),
                      ),
                    ],
                    selected: {preference.mode},
                    onSelectionChanged: (selection) => unawaited(
                      context.read<ThemePreference>().setMode(selection.first),
                    ),
                  ),
                ),
              ],
            ),
          ),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('About'),
            trailing: chevron,
            onTap: () => _openRoute(context, const AboutScreen()),
          ),
        ],
      ),
    );
  }
}
