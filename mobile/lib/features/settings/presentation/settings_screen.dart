import 'package:flutter/material.dart';

import '../../../core/services/app_services.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../../shared/widgets/speech_gender_picker.dart';
import '../../communication/domain/sentence_realiser.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../shared/widgets/app_widgets.dart';
import '../../../core/data/backup/backup_service.dart';
import '../../communication/presentation/literacy_screen.dart';
import 'backup_screen.dart';
import 'support_level_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({required this.appState, this.backupService, super.key});

  final AppState appState;

  /// Null when the composition root did not supply one — the backup row is
  /// then hidden rather than opening a screen that cannot work.
  final BackupService? backupService;

  String _levelLabel(AppLocalizations l10n, String level) => switch (level) {
    'Intermediate' => l10n.intermediateSupportLevel,
    'Advanced' => l10n.advancedSupportLevel,
    _ => l10n.beginnerSupportLevel,
  };

  Future<void> _childDialog(
    BuildContext context,
    AppLocalizations l10n, {
    ChildProfile? existing,
  }) async {
    // The dialog owns its controller — see _ChildProfileDialog.
    final draft = await showDialog<_ChildDraft>(
      context: context,
      builder: (_) => _ChildProfileDialog(existing: existing),
    );
    if (draft == null) return;
    if (existing == null) {
      appState.addChild(
        name: draft.name,
        supportLevel: draft.level,
        speechGender: draft.speechGender,
      );
    } else {
      appState.updateChild(
        id: existing.id,
        name: draft.name,
        supportLevel: draft.level,
        speechGender: draft.speechGender,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AnimatedBuilder(
      animation: appState,
      builder: (context, _) {
        final isUrdu = appState.locale.languageCode == 'ur';
        return Scaffold(
          appBar: AppBar(title: Text(l10n.settingsTitle)),
          body: ListView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            children: [
              SectionHeader(
                title: l10n.displaySectionTitle,
                accent: context.palette.sensory,
              ),
              SwitchListTile(
                title: Text(l10n.sensoryMode),
                subtitle: Text(l10n.sensoryModeSubtitle),
                value: appState.sensoryMode,
                onChanged: appState.toggleSensoryMode,
              ),
              ListTile(
                title: Text(l10n.languageLabel),
                subtitle: Text(isUrdu ? l10n.languageUrdu : l10n.languageEnglish),
                trailing: DropdownButton<Locale>(
                  value: appState.locale,
                  items: [
                    DropdownMenuItem(
                      value: const Locale('en'),
                      child: Text(l10n.languageEnglish),
                    ),
                    DropdownMenuItem(
                      value: const Locale('ur'),
                      child: Text(l10n.languageUrdu),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) appState.setLocale(value);
                  },
                ),
              ),
              ListTile(
                key: const ValueKey('open-literacy'),
                leading: Icon(
                  Icons.menu_book_outlined,
                  color: context.palette.communicate,
                ),
                title: Text(l10n.literacyTitle),
                subtitle: Text(l10n.literacySubtitle),
                isThreeLine: true,
                onTap: () => LiteracyScreen.openGated(context, appState),
              ),
              ListTile(
                leading: Icon(Icons.tune, color: context.palette.learning),
                title: Text(l10n.supportLevel),
                subtitle: Text(l10n.supportLevelSubtitle),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SupportLevelScreen(appState: appState),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              SectionHeader(
                title: l10n.parentLockTitle,
                accent: context.palette.routine,
              ),
              SwitchListTile(
                key: const ValueKey('child-mode-switch'),
                secondary: const Icon(Icons.child_friendly_outlined),
                title: Text(l10n.childModeLabel),
                subtitle: Text(l10n.childModeSubtitle),
                value: appState.childMode,
                onChanged: appState.setChildMode,
              ),
              const SizedBox(height: AppSpacing.lg),
              SectionHeader(
                title: l10n.profilesSectionTitle,
                accent: context.palette.communicate,
              ),
              RadioGroup<String>(
                groupValue: appState.selectedChild.id,
                onChanged: (value) {
                  if (value != null) appState.selectChild(value);
                },
                child: Column(
                  children: [
                    for (final child in appState.children)
                      RadioListTile<String>(
                        key: ValueKey('child-option-${child.id}'),
                        value: child.id,
                        title: Text(child.name),
                        subtitle: Text(_levelLabel(l10n, child.supportLevel)),
                        secondary: IconButton(
                          key: ValueKey('edit-child-${child.id}'),
                          icon: const Icon(Icons.edit_outlined),
                          tooltip: l10n.editProfileTitle,
                          onPressed: () =>
                              _childDialog(context, l10n, existing: child),
                        ),
                      ),
                  ],
                ),
              ),
              ListTile(
                key: const ValueKey('add-child-tile'),
                leading: const Icon(Icons.person_add_alt_outlined),
                title: Text(l10n.addChildLabel),
                onTap: () => _childDialog(context, l10n),
              ),
              const SizedBox(height: AppSpacing.lg),
              if (backupService != null)
                ListTile(
                  key: const ValueKey('open-backup'),
                  leading: Icon(
                    Icons.backup_outlined,
                    color: context.palette.routine,
                  ),
                  title: Text(l10n.backupTileTitle),
                  subtitle: Text(l10n.backupTileSubtitle),
                  onTap: () => BackupScreen.openGated(
                    context,
                    appState,
                    backupService!,
                  ),
                ),
              ListTile(
                leading: const Icon(Icons.privacy_tip_outlined),
                title: Text(l10n.privacySafety),
                subtitle: Text(l10n.privacySafetySubtitle),
                onTap: () {},
              ),
              ListTile(
                leading: Icon(
                  appState.localOnly ? Icons.login : Icons.logout,
                ),
                title: Text(
                  appState.localOnly ? l10n.signIn : l10n.signOut,
                ),
                onTap: () async {
                  await appState.signOut();
                  if (!context.mounted) return;
                  // Settings is a pushed route, so the shell swapping to the
                  // auth screen underneath it was invisible. Return to the
                  // root so the sign-in form is what the caregiver sees.
                  Navigator.of(context).popUntil((route) => route.isFirst);
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

/// What the child-profile dialog returns.
class _ChildDraft {
  const _ChildDraft({
    required this.name,
    required this.level,
    this.speechGender,
  });

  final String name;
  final String level;
  final UrduGender? speechGender;
}

/// Create or edit a child profile.
///
/// Owns its `TextEditingController` so Flutter disposes it on unmount. The
/// caller cannot safely dispose one when `showDialog` resolves — the route
/// is still animating out and still rebuilding the field at that point.
class _ChildProfileDialog extends StatefulWidget {
  const _ChildProfileDialog({this.existing});

  final ChildProfile? existing;

  @override
  State<_ChildProfileDialog> createState() => _ChildProfileDialogState();
}

class _ChildProfileDialogState extends State<_ChildProfileDialog> {
  late final TextEditingController _name =
      TextEditingController(text: widget.existing?.name);
  late String _level = widget.existing?.supportLevel ?? 'Beginner';
  late UrduGender? _speechGender = widget.existing?.speechGender;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String _levelLabel(AppLocalizations l10n, String level) => switch (level) {
    'Intermediate' => l10n.intermediateSupportLevel,
    'Advanced' => l10n.advancedSupportLevel,
    _ => l10n.beginnerSupportLevel,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isNew = widget.existing == null;
    return AlertDialog(
      title: Text(isNew ? l10n.addChildLabel : l10n.editProfileTitle),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: ValueKey(isNew ? 'add-child-name' : 'edit-child-name'),
            controller: _name,
            autofocus: true,
            decoration: InputDecoration(
              labelText: l10n.childNameLabel,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          SpeechGenderPicker(
            value: _speechGender,
            onChanged: (value) => setState(() => _speechGender = value),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              for (final candidate in const [
                'Beginner',
                'Intermediate',
                'Advanced',
              ])
                ChoiceChip(
                  label: Text(_levelLabel(l10n, candidate)),
                  selected: _level == candidate,
                  onSelected: (_) => setState(() => _level = candidate),
                ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: ValueKey(isNew ? 'add-child-save' : 'edit-child-save'),
          onPressed: () {
            final name = _name.text.trim();
            if (name.isEmpty) return;
            Navigator.of(context).pop(
              _ChildDraft(
                name: name,
                level: _level,
                speechGender: _speechGender,
              ),
            );
          },
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
