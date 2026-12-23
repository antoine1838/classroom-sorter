/// Écran d'accueil : la liste des classes.
library;

import 'package:material_ui/material_ui.dart';

import '../actions/class_group_ops.dart';
import '../app_state.dart';
import '../l10n/data_cleanup_localizations.dart';
import '../l10n/generated/app_localizations.dart';
import '../models/classroom.dart';
import '../services/plan_file_service.dart';
import '../tutorial/tutorial_guide.dart';
import '../widgets/privacy_export_dialog.dart';
import '../widgets/text_prompt_dialog.dart';
import '../widgets/unsaved_strip.dart';
import 'class_editor_screen.dart';
import 'faq_screen.dart';
import 'plan_history_screen.dart';
import 'settings_screen.dart';

enum _HomeHelpAction { currentScreen, faq }

/// Sous cette largeur, les cinq raccourcis de la barre passent sur une 2ᵉ ligne.
const _kHomeToolbarWrapWidth = 520;

/// Icônes plus serrées avant le passage sur deux lignes.
const _kHomeToolbarCompactWidth = 600;

/// Carte classe : les trois actions passent en colonne plutôt qu’en rangée.
const _kClassCardVerticalActionsWidth = 400;

class HomeScreen extends StatelessWidget {
  final AppState state;
  final PlanFileService _planFileService;

  HomeScreen({super.key, required this.state, PlanFileService? planFileService})
    : _planFileService = planFileService ?? PlanFileService();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final width = MediaQuery.sizeOf(context).width;
    final wrapToolbar = width < _kHomeToolbarWrapWidth;
    final compactToolbar = width < _kHomeToolbarCompactWidth;
    final toolbarActions = _toolbarActions(
      context,
      l10n,
      compact: wrapToolbar || compactToolbar,
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.myClasses),
        actions: wrapToolbar ? null : toolbarActions,
        bottom: wrapToolbar
            ? PreferredSize(
                preferredSize: const Size.fromHeight(44),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 4, bottom: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: toolbarActions,
                    ),
                  ),
                ),
              )
            : null,
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _addClass(context),
        icon: const Icon(Icons.add),
        label: Text(l10n.newClass),
      ),
      // L'AppBar traite déjà l'encoche supérieure. Le contenu et l'action de
      // création doivent en revanche rester hors des barres latérales et de
      // navigation quand Android impose le rendu bord à bord.
      body: SafeArea(
        top: false,
        child: ListenableBuilder(listenable: state, builder: _buildBody),
      ),
    );
  }

  Widget _buildBody(BuildContext context, Widget? _) {
    if (state.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final content = _buildClassesContent(context);
    final message = state.persistenceMessage;
    // Bandeau fermé mais toujours rien d'enregistré : la ligne prend le relais.
    final body = message == null
        ? Column(
            children: [
              UnsavedStrip(state: state, l10n: AppLocalizations.of(context)!),
              Expanded(child: content),
            ],
          )
        : _withPersistenceBanner(
            context,
            content,
            _localizedPersistenceMessage(context, message),
          );
    return Stack(
      children: [
        body,
        if (!state.tutorialSeen)
          _FirstTutorialPrompt(
            state: state,
            onStart: () => _startTutorial(context),
          ),
      ],
    );
  }

  String _localizedPersistenceMessage(BuildContext context, String fallback) {
    final l10n = AppLocalizations.of(context);
    if (l10n == null) return fallback;
    final messages = state.persistenceNotices.map(
      (notice) => switch (notice) {
        PersistenceNotice.classesRecovered => l10n.persistenceClassesRecovered,
        PersistenceNotice.roomsRecovered => l10n.persistenceRoomsRecovered,
        PersistenceNotice.classesCleaned => localizedPersistenceCleanup(
          state.loadedClassCleanup,
          l10n,
        ),
        PersistenceNotice.classesPartial => l10n.persistenceClassesPartial(
          state.skippedClassCount,
        ),
        PersistenceNotice.roomsPartial => l10n.persistenceRoomsPartial(
          state.skippedRoomCount,
        ),
        PersistenceNotice.loadFailed => l10n.persistenceLoadFailed,
        PersistenceNotice.classesCorrupted => l10n.persistenceClassesCorrupted,
        PersistenceNotice.roomsCorrupted => l10n.persistenceRoomsCorrupted,
        PersistenceNotice.saveFailed => l10n.persistenceSaveFailed,
      },
    );
    return messages.isEmpty ? fallback : messages.join('\n');
  }

  Widget _buildClassesContent(BuildContext context) {
    if (state.classes.isEmpty) {
      return _EmptyState(
        onAdd: () => _addClass(context),
        onAddDemo: () => _addDemoClass(context),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
      itemCount: state.classes.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, i) => _buildClassCard(context, state.classes[i]),
    );
  }

  Widget _buildClassCard(BuildContext context, ClassGroup c) {
    final l10n = AppLocalizations.of(context)!;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final verticalActions =
              constraints.maxWidth < _kClassCardVerticalActionsWidth;
          final compact =
              constraints.maxWidth < _kClassCardVerticalActionsWidth + 40;
          final title = c.name.isEmpty ? l10n.classDefaultName : c.name;
          final subtitle = l10n.classSummary(
            c.students.length,
            c.room.capacity,
          );
          final actions = _classCardActions(
            context,
            l10n,
            c,
            compact: compact,
            vertical: verticalActions,
          );
          return InkWell(
            onTap: () => _open(context, c),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(child: Text('${c.students.length}')),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                  actions,
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  List<Widget> _toolbarActions(
    BuildContext context,
    AppLocalizations l10n, {
    required bool compact,
  }) {
    final style = compact ? _compactIconButtonStyle : null;
    return [
      IconButton(
        style: style,
        icon: const Icon(Icons.auto_awesome_outlined),
        tooltip: l10n.addDemoClass,
        onPressed: () => _addDemoClass(context),
      ),
      IconButton(
        style: style,
        icon: const Icon(Icons.file_open_outlined),
        tooltip: l10n.importPlanFile,
        onPressed: () => _importPlanFile(context),
      ),
      IconButton(
        style: style,
        icon: const Icon(Icons.settings_outlined),
        tooltip: l10n.settings,
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                SettingsScreen(state: state, planFileService: _planFileService),
          ),
        ),
      ),
      IconButton(
        style: style,
        icon: const Icon(Icons.school_outlined),
        tooltip: l10n.tutorialTitle,
        onPressed: () => _startTutorial(context),
      ),
      PopupMenuButton<_HomeHelpAction>(
        tooltip: l10n.homeHelp,
        icon: const Icon(Icons.help_outline),
        padding: compact ? EdgeInsets.zero : const EdgeInsets.all(8),
        constraints: compact
            ? const BoxConstraints(minWidth: 40, minHeight: 40)
            : const BoxConstraints(minWidth: 48, minHeight: 48),
        onSelected: (action) => switch (action) {
          _HomeHelpAction.currentScreen => showTutorialGuide(
            context,
            topic: TutorialTopic.home,
          ),
          _HomeHelpAction.faq => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const FaqScreen())),
        },
        itemBuilder: (context) => [
          PopupMenuItem(
            value: _HomeHelpAction.currentScreen,
            child: Text(l10n.homeHelp),
          ),
          PopupMenuItem(value: _HomeHelpAction.faq, child: Text(l10n.faqTitle)),
        ],
      ),
    ];
  }

  Widget _classCardActions(
    BuildContext context,
    AppLocalizations l10n,
    ClassGroup c, {
    required bool compact,
    required bool vertical,
  }) {
    final style = compact ? _compactIconButtonStyle : null;
    final buttons = [
      IconButton(
        style: style,
        icon: const Icon(Icons.history),
        tooltip: l10n.planHistory,
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PlanHistoryScreen(state: state, classGroup: c),
          ),
        ),
      ),
      IconButton(
        style: style,
        icon: const Icon(Icons.save_alt_outlined),
        tooltip: l10n.exportPlanFile,
        onPressed: () => _exportPlanFile(context, c),
      ),
      IconButton(
        style: style,
        icon: const Icon(Icons.delete_outline),
        tooltip: l10n.delete,
        onPressed: () => _confirmDelete(context, c),
      ),
    ];
    if (vertical) {
      return Column(mainAxisSize: MainAxisSize.min, children: buttons);
    }
    return Row(mainAxisSize: MainAxisSize.min, children: buttons);
  }

  ButtonStyle? get _compactIconButtonStyle => IconButton.styleFrom(
    visualDensity: VisualDensity.compact,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    minimumSize: const Size(40, 40),
    iconSize: 22,
  );

  Widget _withPersistenceBanner(
    BuildContext context,
    Widget content,
    String message,
  ) {
    final isError = state.persistenceMessageIsError;
    final cs = Theme.of(context).colorScheme;
    final foreground = isError ? cs.onErrorContainer : cs.onTertiaryContainer;
    return Column(
      children: [
        MaterialBanner(
          leading: Icon(
            isError ? Icons.error_outline : Icons.restore,
            color: foreground,
          ),
          backgroundColor: isError ? cs.errorContainer : cs.tertiaryContainer,
          content: Text(message, style: TextStyle(color: foreground)),
          actions: [
            if (state.canRetryPersistence)
              TextButton(
                onPressed: state.retryPersistence,
                child: Text(AppLocalizations.of(context)!.retry),
              ),
            TextButton(
              onPressed: state.dismissPersistenceMessage,
              child: Text(AppLocalizations.of(context)!.close),
            ),
          ],
        ),
        Expanded(child: content),
      ],
    );
  }

  void _open(BuildContext context, ClassGroup c) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ClassEditorScreen(state: state, cls: c),
      ),
    );
  }

  Future<void> _exportPlanFile(
    BuildContext context,
    ClassGroup classGroup,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    // Pris avant les attentes : un échec doit se dire même si l'écran a changé.
    final messenger = ScaffoldMessenger.of(context);
    if (!await confirmPrivacyExport(context, l10n.exportPlanFile)) return;
    try {
      final exported = await _planFileService.exportClass(
        classGroup,
        dialogTitle: l10n.exportPlanFile,
      );
      if (exported) {
        messenger.showSnackBar(SnackBar(content: Text(l10n.fileExported)));
      }
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.exportFailed)));
    }
  }

  Future<void> _importPlanFile(BuildContext context) async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final imported = await _planFileService.importFile();
      if (imported == null || !context.mounted) return;
      if (imported.isBackup) {
        state.restoreBackup(imported.classes, imported.savedRooms);
      } else {
        state.importClass(imported.classes.single, l10n);
      }
      // Un fichier nettoyé à la lecture le dit : sans cela, des places ou des
      // règles disparaîtraient sans que personne sache pourquoi.
      final cleanup = imported.cleanup;
      final done = imported.isBackup
          ? l10n.backupImported(imported.classes.length)
          : l10n.fileImported;
      final message = cleanup.isEmpty
          ? done
          : '$done ${localizedDataCleanup(cleanup, l10n)}';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      // Toute erreur se dit, y compris un fichier déplacé ou refusé par le
      // système : sinon l'appui sur « Importer » reste sans effet visible.
      if (!context.mounted) return;
      final message = switch (error) {
        NewerPlanFileException() => l10n.newerPlanFile,
        FormatException() => l10n.invalidPlanFile,
        _ => l10n.unreadableFile,
      };
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _addClass(BuildContext context) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => TextPromptDialog(
        title: AppLocalizations.of(context)!.className,
        hint: AppLocalizations.of(context)!.classNameHint,
        confirmLabel: AppLocalizations.of(context)!.create,
      ),
    );
    if (name == null) return;
    if (!context.mounted) return;
    final c = state.addClass(name, AppLocalizations.of(context)!);

    if (context.mounted) {
      // Salle neuve, aucun plan à perdre : la disposition est proposée tout
      // de suite plutôt que de laisser l'utilisateur la découvrir plus tard
      // dans l'onglet Salle. Annuler garde la salle par défaut.
      final result = await pickInitialRoomLayout(
        context,
        state: state,
        initialRows: c.room.rows,
        initialCols: c.room.cols,
      );
      if (result != null) {
        final (room, savedRoomId) = result;
        ClassGroupOps(
          c,
          commit: state.touch,
        ).applyRoom(room, savedRoomId: savedRoomId);
      }
    }

    if (context.mounted) _open(context, c);
  }

  Future<void> _addDemoClass(BuildContext context) async {
    final c = await state.addDemoClass();
    if (context.mounted) _open(context, c);
  }

  Future<void> _startTutorial(BuildContext context) async {
    state.markTutorialSeen();
    await showTutorialGuide(
      context,
      topic: TutorialTopic.home,
      continuesTutorial: true,
    );
    if (!context.mounted) return;
    final demo = await state.loadTemporaryDemoClass();
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            ClassEditorScreen(state: state, cls: demo, startTutorial: true),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, ClassGroup c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(AppLocalizations.of(context)!.deleteClassTitle),
        content: Text(
          AppLocalizations.of(context)!.deleteClassDescription(c.name),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(AppLocalizations.of(context)!.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(AppLocalizations.of(context)!.delete),
          ),
        ],
      ),
    );
    if (ok == true) state.deleteClass(c);
  }
}

class _FirstTutorialPrompt extends StatefulWidget {
  const _FirstTutorialPrompt({required this.state, required this.onStart});

  final AppState state;

  /// Déroule le tutoriel. Doit vivre hors de ce widget : il disparaît de
  /// l'arbre dès que le tutoriel est marqué comme vu.
  final Future<void> Function() onStart;

  @override
  State<_FirstTutorialPrompt> createState() => _FirstTutorialPromptState();
}

class _FirstTutorialPromptState extends State<_FirstTutorialPrompt> {
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || widget.state.tutorialSeen) return;
      final start = await showTutorialWelcome(context);
      if (start == true) {
        await widget.onStart();
      } else {
        widget.state.markTutorialSeen();
      }
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _EmptyState extends StatelessWidget {
  final VoidCallback onAdd;
  final VoidCallback onAddDemo;
  const _EmptyState({required this.onAdd, required this.onAddDemo});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.chair_alt_outlined, size: 72, color: cs.primary),
            const SizedBox(height: 16),
            Text(
              AppLocalizations.of(context)!.noClasses,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              AppLocalizations.of(context)!.emptyClassesDescription,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 20),
            // Wrap plutôt que deux boutons côte à côte : sur écran étroit, le
            // second passe sous le premier au lieu de couper les libellés.
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              runSpacing: 12,
              children: [
                FilledButton.icon(
                  onPressed: onAdd,
                  icon: const Icon(Icons.add),
                  label: Text(AppLocalizations.of(context)!.createFirstClass),
                ),
                FilledButton.tonalIcon(
                  onPressed: onAddDemo,
                  icon: const Icon(Icons.auto_awesome_outlined),
                  label: Text(AppLocalizations.of(context)!.demoClass),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
