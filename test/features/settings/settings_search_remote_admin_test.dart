// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// The Settings screen depends on too many services to pump whole, so this
// pins the wiring in source, as the other settings_screen tests do: a search
// that matches Remote Administration shows the same live card as the
// unfiltered list (target node, node count, Admin Keys warning), not a plain
// row that hides whether remote admin is active.
void main() {
  late String flat;
  // The Device and Modules rows, shared with a remote node's Admin Settings.
  late String sections;

  String read(String path) {
    final file = File(path);
    expect(file.existsSync(), true);
    return file.readAsStringSync().replaceAll(RegExp(r'\s+'), ' ');
  }

  setUpAll(() {
    flat = read('lib/features/settings/settings_screen.dart');
    sections = read('lib/features/settings/widgets/radio_config_sections.dart');
  });

  test('the Remote Administration search item renders the live selector', () {
    final item = flat.indexOf(
      'title: context.l10n.settingsSearchRemoteAdminTitle',
    );
    expect(item, isNot(-1));
    final next = flat.indexOf('_SearchableSettingItem(', item);
    final body = flat.substring(item, next == -1 ? flat.length : next);
    expect(
      body.contains(
        'sectionBuilder: (context, ref) => _adminableNodeCount(ref) == 0 '
        '? null : _buildRemoteAdminSelector(context, ref)',
      ),
      true,
      reason:
          'search must show the same card as the unfiltered list, and '
          'fall back to the plain row only when no node can be administered',
    );
  });

  test('search results render a sectionBuilder before the plain rows', () {
    final results = flat.indexOf('List<Widget> _buildSearchResultsSlivers(');
    expect(results, isNot(-1));
    final builder = flat.indexOf(
      'items.first.sectionBuilder!(context, ref)',
      results,
    );
    final header = flat.indexOf(
      'SettingsListSectionHeader(title: section)',
      results,
    );
    expect(builder, isNot(-1));
    expect(builder < header, true);
  });

  // RegionSelectionScreen writes to the connected radio and reboots it, so
  // while remote admin targets another node the region shortcut must open
  // Radio Configuration, which writes to that node.
  test('both region entry points go through one remote-aware router', () {
    final pattern = RegExp(
      r'onTap: \(\) => openRegionSettings\(context, ref\)',
    );
    expect(
      pattern.allMatches(flat).length + pattern.allMatches(sections).length,
      2,
      reason: 'the Device tile and the search item share the router',
    );
    expect(
      RegExp(r'RegionSelectionScreen\(').allMatches(flat).length +
          RegExp(r'RegionSelectionScreen\(').allMatches(sections).length,
      1,
      reason: 'only the router may open the local-only region picker',
    );
    final router = sections.indexOf('void openRegionSettings(');
    expect(router, isNot(-1));
    final body = sections.substring(router, sections.indexOf('class ', router));
    expect(body.contains('ref.read(remoteAdminTargetProvider) != null'), true);
    expect(
      body.contains(
        'isRemote ? const RadioConfigScreen() '
        ': const RegionSelectionScreen(isInitialSetup: false)',
      ),
      true,
    );
  });

  test('the region tile names the remote node instead of the local region', () {
    expect(
      sections.contains(
        'final regionSubtitle = remoteAdminNode != null '
        '? l10n.settingsTileRegionRemoteSubtitle(',
      ),
      true,
    );
    expect(
      sections.contains('final localRegionUnset = remoteAdminNode == null &&'),
      true,
      reason: 'the unset warning is about the local radio only',
    );
  });

  test('the selector and the search share one adminable-node rule', () {
    expect(
      RegExp(r'node\.hasPublicKey').allMatches(flat).length,
      1,
      reason: 'the public-key filter lives only in _adminableNodeCount',
    );
  });
}
