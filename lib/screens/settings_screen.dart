/// Écran Réglages : préférences globales de l'application.
library;

import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../l10n/generated/app_localizations.dart';
import '../models/student.dart';
import '../services/plan_file_service.dart';
import '../widgets/privacy_export_dialog.dart';
import '../widgets/seat_grid.dart' show genderPaletteColors;

/// Aperçu d'une palette (garçon, fille) pour le sélecteur ci-dessous. Doit
/// tenir dans la boîte 20×20 que [ChoiceChip] réserve à son avatar (sinon
/// débordement, voir issue #27 : plantage constaté sur écran étroit).
Widget _paletteIcon(GenderColorPalette palette) {
  final (garcon, fille) = genderPaletteColors(palette);
  Widget dot(Color color) => Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [dot(garcon), const SizedBox(width: 3), dot(fille)],
  );
}

class SettingsScreen extends StatelessWidget {
  final AppState state;
  final PlanFileService _planFileService;

  SettingsScreen({
    super.key,
    required this.state,
    PlanFileService? planFileService,
  }) : _planFileService = planFileService ?? PlanFileService();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.settings)),
      // L'AppBar couvre l'inset supérieur ; les réglages restent quant à eux
      // accessibles au-dessus de la barre de navigation en bord à bord.
      body: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: state,
          builder: (context, _) => ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                l10n.studentsView,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                l10n.studentsViewDescription,
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 12),
              SegmentedButton<StudentsViewMode>(
                segments: [
                  ButtonSegment(
                    value: StudentsViewMode.complete,
                    label: Text(l10n.studentsViewComplete),
                    icon: const Icon(Icons.table_rows_outlined),
                  ),
                  ButtonSegment(
                    value: StudentsViewMode.compact,
                    label: Text(l10n.studentsViewCompact),
                    icon: const Icon(Icons.view_week_outlined),
                  ),
                ],
                selected: {state.studentsViewMode},
                onSelectionChanged: (selection) =>
                    state.setStudentsViewMode(selection.first),
              ),
              const SizedBox(height: 24),
              Text(
                l10n.genderColors,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                l10n.genderColorsDescription,
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final palette in GenderColorPalette.values)
                    ChoiceChip(
                      avatar: _paletteIcon(palette),
                      showCheckmark: false,
                      label: Text(_paletteLabel(palette, l10n)),
                      selected: state.genderColorPalette == palette,
                      onSelected: (_) => state.setGenderColorPalette(palette),
                    ),
                ],
              ),
              const SizedBox(height: 24),
              Text(
                l10n.language,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                l10n.languageDescription,
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 12),
              SegmentedButton<LocalePreference>(
                segments: [
                  ButtonSegment(
                    value: LocalePreference.system,
                    label: Text(l10n.languageSystem),
                  ),
                  ButtonSegment(
                    value: LocalePreference.french,
                    label: Text(l10n.languageFrench),
                  ),
                  ButtonSegment(
                    value: LocalePreference.english,
                    label: Text(l10n.languageEnglish),
                  ),
                ],
                selected: {state.localePreference},
                onSelectionChanged: (selection) =>
                    state.setLocalePreference(selection.first),
              ),
              const SizedBox(height: 24),
              Text(l10n.theme, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(l10n.themeDescription, style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 12),
              SegmentedButton<ThemePreference>(
                segments: [
                  ButtonSegment(
                    value: ThemePreference.system,
                    label: Text(l10n.themeSystem),
                  ),
                  ButtonSegment(
                    value: ThemePreference.light,
                    label: Text(l10n.themeLight),
                  ),
                  ButtonSegment(
                    value: ThemePreference.dark,
                    label: Text(l10n.themeDark),
                  ),
                ],
                selected: {state.themePreference},
                onSelectionChanged: (selection) =>
                    state.setThemePreference(selection.first),
              ),
              _DataSection(state: state, planFileService: _planFileService),
            ],
          ),
        ),
      ),
    );
  }
}

/// Exports qui concernent toutes les données. Rien ne s'affiche tant qu'il n'y
/// a rien à exporter.
class _DataSection extends StatefulWidget {
  const _DataSection({required this.state, required this.planFileService});

  final AppState state;
  final PlanFileService planFileService;

  @override
  State<_DataSection> createState() => _DataSectionState();
}

class _DataSectionState extends State<_DataSection> {
  late final Future<String?> _recovery = widget.state.loadRecoveryData();

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    future: _recovery,
    builder: (context, snapshot) {
      final recovery = snapshot.data;
      final state = widget.state;
      final hasData = state.classes.isNotEmpty || state.savedRooms.isNotEmpty;
      if (recovery == null && !hasData) return const SizedBox.shrink();
      final l10n = AppLocalizations.of(context)!;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 24),
          Text(
            l10n.dataSection,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (hasData)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.save_alt_outlined),
              title: Text(l10n.exportAll),
              subtitle: Text(l10n.exportAllDescription),
              onTap: () => _export(
                context,
                l10n.exportAll,
                () => widget.planFileService.exportBackup(
                  state.classes,
                  state.savedRooms,
                  dialogTitle: l10n.exportAll,
                ),
              ),
            ),
          if (recovery != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.restore_page_outlined),
              title: Text(l10n.exportRecovery),
              subtitle: Text(l10n.exportRecoveryDescription),
              onTap: () => _export(
                context,
                l10n.exportRecovery,
                () => widget.planFileService.exportRecovery(
                  recovery,
                  dialogTitle: l10n.exportRecovery,
                ),
              ),
            ),
        ],
      );
    },
  );

  Future<void> _export(
    BuildContext context,
    String confirmLabel,
    Future<bool> Function() export,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    if (!await confirmPrivacyExport(context, confirmLabel)) return;
    try {
      if (await export()) {
        messenger.showSnackBar(SnackBar(content: Text(l10n.fileExported)));
      }
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.exportFailed)));
    }
  }
}

String _paletteLabel(GenderColorPalette palette, AppLocalizations l10n) =>
    switch (palette) {
      GenderColorPalette.violetAmbre => l10n.paletteVioletAmber,
      GenderColorPalette.tealCorail => l10n.paletteTealCoral,
      GenderColorPalette.bleuRoseAdouci => l10n.paletteBlueSoftPink,
      GenderColorPalette.bleuOrange => l10n.paletteBlueOrange,
      GenderColorPalette.vertRose => l10n.paletteGreenPink,
    };
