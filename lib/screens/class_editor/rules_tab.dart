part of '../class_editor_screen.dart';

// ---------------------------------------------------------------------------
// Onglet RÈGLES
// ---------------------------------------------------------------------------

class _RulesTab extends StatelessWidget {
  final AppState state;
  final ClassGroup cls;
  const _RulesTab({required this.state, required this.cls});

  ClassGroupOps get _ops => ClassGroupOps(cls, commit: state.touch);

  String _describe(Rule r, AppLocalizations l10n) {
    final a = _nameOf(cls.studentById(r.studentAId), l10n);
    final b = _nameOf(cls.studentById(r.studentBId), l10n);
    final base = switch (r.type) {
      RuleType.fixedSeat =>
        '$a → ${l10n.rowNumber((r.seatRow ?? 0) + 1)}, ${l10n.columnNumber((r.seatCol ?? 0) + 1)}',
      RuleType.frontZone => '$a ${l10n.ruleFrontZone} (${r.frontRows})',
      RuleType.separate => '${l10n.ruleSeparate} $a / $b',
      RuleType.keepTogether => '${l10n.ruleKeepTogether} $a / $b',
    };
    return base;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = _l10n(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        Text(
          l10n.balanceObjectives,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 2),
        Text(
          l10n.balanceObjectivesDescription,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        Card(
          child: Column(
            children: [
              SwitchListTile(
                secondary: const Icon(Icons.diversity_3),
                title: Text(l10n.mixGender),
                subtitle: Text(l10n.mixGenderDescription),
                value: cls.balance.mixGender,
                onChanged: (v) {
                  _ops.updateBalance((balance) => balance.mixGender = v);
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.swap_vert),
                title: Text(l10n.mixLevels),
                subtitle: Text(l10n.mixLevelsDescription),
                value: cls.balance.mixLevel,
                onChanged: (v) {
                  _ops.updateBalance((balance) => balance.mixLevel = v);
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.bolt),
                title: Text(l10n.separateRestless),
                subtitle: Text(l10n.separateRestlessDescription),
                value: cls.balance.separateAgites,
                onChanged: (v) {
                  _ops.updateBalance((balance) => balance.separateAgites = v);
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.visibility_off),
                title: Text(l10n.moveNearBoard),
                subtitle: Text(l10n.moveNearBoardDescription),
                value: cls.balance.frontForPoorEyesight,
                onChanged: (v) {
                  _ops.updateBalance(
                    (balance) => balance.frontForPoorEyesight = v,
                  );
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.height),
                title: Text(l10n.avoidTallInFront),
                subtitle: Text(l10n.avoidTallInFrontDescription),
                value: cls.balance.avoidTallInFrontOfShort,
                onChanged: (v) {
                  _ops.updateBalance(
                    (balance) => balance.avoidTallInFrontOfShort = v,
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Text(l10n.rulesTab, style: Theme.of(context).textTheme.titleMedium),
            const Spacer(),
            FilledButton.icon(
              onPressed: cls.students.isEmpty ? null : () => _addRule(context),
              icon: const Icon(Icons.add),
              label: Text(l10n.rule),
            ),
          ],
        ),
        if (cls.students.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(l10n.addStudentsFirst),
          ),
        if (cls.rules.isEmpty && cls.students.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(l10n.noRules),
          ),
        for (final r in cls.rules)
          Card(
            child: ListTile(
              onTap: () => _editRule(context, r),
              leading: Icon(
                r.hard ? Icons.lock : Icons.tune,
                color: r.hard ? Colors.red.shade400 : Colors.orange.shade600,
              ),
              title: Text(_describe(r, l10n)),
              subtitle: Text(
                '${_ruleLabel(r.type, l10n)} · '
                '${r.hard ? l10n.required : l10n.preference}',
              ),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: l10n.deleteRule,
                onPressed: () => _deleteRule(context, r),
              ),
            ),
          ),
      ],
    );
  }

  void _deleteRule(BuildContext context, Rule rule) {
    final l10n = _l10n(context);
    final ops = _ops;
    final index = cls.rules.indexOf(rule);
    ops.removeRule(rule);
    showUndoSnackBar(
      ScaffoldMessenger.of(context),
      key: '${cls.id}:rule',
      message: l10n.ruleDeleted,
      undoLabel: l10n.undo,
      undo: () => ops.restoreRule(rule, index),
    );
  }

  Future<void> _addRule(BuildContext context) async {
    final rule = await _askRule(context);
    if (rule == null) return;
    _ops.addRule(rule);
  }

  Future<void> _editRule(BuildContext context, Rule previous) async {
    final rule = await _askRule(context, initial: previous);
    if (rule == null) return;
    _ops.replaceRule(previous, rule);
  }

  Future<Rule?> _askRule(BuildContext context, {Rule? initial}) {
    final l10n = _l10n(context);
    return showDialog<Rule>(
      context: context,
      builder: (_) => _RuleFormDialog(cls: cls, l10n: l10n, initial: initial),
    );
  }
}

class _RuleFormDialog extends StatefulWidget {
  final ClassGroup cls;
  final AppLocalizations l10n;

  /// La règle à modifier, ou `null` pour en créer une.
  final Rule? initial;
  const _RuleFormDialog({required this.cls, required this.l10n, this.initial});

  @override
  State<_RuleFormDialog> createState() => _RuleFormDialogState();
}

class _RuleFormDialogState extends State<_RuleFormDialog> {
  RuleType _type = RuleType.separate;
  String? _studentA;
  String? _studentB;
  int _row = 0;
  int _col = 0;
  int _frontRows = 1;
  bool _hard = true;

  List<Student> _sortedStudents() =>
      [...widget.cls.students]..sort(compareStudentsByName);

  @override
  void initState() {
    super.initState();
    final students = _sortedStudents();
    _studentA = students.isNotEmpty ? students.first.id : null;
    _studentB = students.length > 1 ? students[1].id : null;

    final rule = widget.initial;
    if (rule == null) return;
    _type = rule.type;
    _studentA = rule.studentAId;
    _studentB = rule.studentBId ?? _studentB;
    _row = (rule.seatRow ?? 0).clamp(0, widget.cls.room.rows - 1);
    _col = (rule.seatCol ?? 0).clamp(0, widget.cls.room.cols - 1);
    _frontRows = rule.frontRows;
    _hard = rule.hard;
  }

  @override
  Widget build(BuildContext context) {
    final students = _sortedStudents();
    final room = widget.cls.room;

    List<DropdownMenuItem<String>> studentItems() => [
      for (final s in students)
        DropdownMenuItem(
          value: s.id,
          child: Text(
            widget.l10n.studentName(s),
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ];

    return AlertDialog(
      title: Text(
        widget.initial == null ? widget.l10n.newRule : widget.l10n.editRule,
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<RuleType>(
              isExpanded: true,
              initialValue: _type,
              decoration: InputDecoration(labelText: widget.l10n.ruleType),
              items: [
                for (final t in RuleType.values)
                  DropdownMenuItem(
                    value: t,
                    child: Text(
                      _ruleLabel(t, widget.l10n),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (v) => setState(() => _type = v ?? _type),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _ruleDescription(_type, widget.l10n),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _studentA,
              decoration: InputDecoration(labelText: widget.l10n.student),
              items: studentItems(),
              onChanged: (v) => setState(() => _studentA = v),
            ),
            if (_type.needsSecondStudent) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _studentB,
                decoration: InputDecoration(
                  labelText: widget.l10n.secondStudent,
                ),
                items: studentItems(),
                onChanged: (v) => setState(() => _studentB = v),
              ),
            ],
            if (_type == RuleType.fixedSeat) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      isExpanded: true,
                      initialValue: _row.clamp(0, room.rows - 1),
                      decoration: InputDecoration(labelText: widget.l10n.row),
                      items: [
                        for (var r = 0; r < room.rows; r++)
                          DropdownMenuItem(
                            value: r,
                            child: Text(widget.l10n.rowNumber(r + 1)),
                          ),
                      ],
                      onChanged: (v) => setState(() => _row = v ?? 0),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      isExpanded: true,
                      initialValue: _col.clamp(0, room.cols - 1),
                      decoration: InputDecoration(
                        labelText: widget.l10n.column,
                      ),
                      items: [
                        for (var c = 0; c < room.cols; c++)
                          DropdownMenuItem(
                            value: c,
                            child: Text(widget.l10n.columnNumber(c + 1)),
                          ),
                      ],
                      onChanged: (v) => setState(() => _col = v ?? 0),
                    ),
                  ),
                ],
              ),
            ],
            if (_type == RuleType.frontZone) ...[
              const SizedBox(height: 12),
              _Stepper(
                label: widget.l10n.boardRows,
                value: _frontRows,
                onMinus: () => setState(
                  () => _frontRows = (_frontRows - 1).clamp(1, room.rows),
                ),
                onPlus: () => setState(
                  () => _frontRows = (_frontRows + 1).clamp(1, room.rows),
                ),
              ),
            ],
            const SizedBox(height: 4),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(widget.l10n.required),
              subtitle: Text(
                _hard
                    ? widget.l10n.requiredDescription
                    : widget.l10n.preferenceDescription,
              ),
              value: _hard,
              onChanged: (v) => setState(() => _hard = v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(widget.l10n.cancel),
        ),
        FilledButton(
          onPressed: () => _submit(context),
          child: Text(
            widget.initial == null ? widget.l10n.add : widget.l10n.save,
          ),
        ),
      ],
    );
  }

  void _submit(BuildContext context) {
    if (_studentA == null) return;
    if (_type.needsSecondStudent) {
      if (_studentB == null || _studentB == _studentA) {
        _snack(context, widget.l10n.chooseDifferentStudents);
        return;
      }
    }
    if (_type == RuleType.fixedSeat && !widget.cls.room.isSeat(_row, _col)) {
      _snack(context, widget.l10n.disabledSeat);
      return;
    }
    final rule = Rule(
      id: widget.initial?.id ?? newId(),
      type: _type,
      studentAId: _studentA!,
      studentBId: _type.needsSecondStudent ? _studentB : null,
      seatRow: _type == RuleType.fixedSeat ? _row : null,
      seatCol: _type == RuleType.fixedSeat ? _col : null,
      frontRows: _frontRows,
      hard: _hard,
    );
    final found = findRuleConflict(widget.cls.rules, rule, widget.cls.room);
    if (found != null) {
      _snack(context, switch (found.conflict) {
        RuleConflict.duplicate => widget.l10n.duplicateRule,
        RuleConflict.opposite => widget.l10n.oppositeRule,
        RuleConflict.awayFromBoard => widget.l10n.seatAwayFromBoard,
        RuleConflict.farApart => widget.l10n.seatsTooFarApart,
        RuleConflict.tooClose => widget.l10n.seatsNextToEachOther,
        RuleConflict.seatTaken => widget.l10n.seatAlreadyImposed(
          _nameOf(widget.cls.studentById(found.other.studentAId), widget.l10n),
        ),
      });
      return;
    }
    if (_makesRulesImpossible(rule)) {
      _snack(context, widget.l10n.impossibleRule);
      return;
    }
    Navigator.pop(context, rule);
  }

  /// Des règles déjà impossibles entre elles ne bloquent pas un ajout étranger.
  bool _makesRulesImpossible(Rule rule) {
    if (!rule.hard) return false;
    final others = [
      for (final r in widget.cls.rules)
        if (r.id != rule.id) r,
    ];
    final room = widget.cls.room;
    return !rulesAreSatisfiable([...others, rule], room) &&
        rulesAreSatisfiable(others, room);
  }

  void _snack(BuildContext context, String msg) {
    // Sans attendre la barre précédente : le message doit suivre le geste.
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }
}

String _ruleLabel(RuleType type, AppLocalizations l10n) => switch (type) {
  RuleType.fixedSeat => l10n.ruleFixedSeat,
  RuleType.frontZone => l10n.ruleFrontZone,
  RuleType.separate => l10n.ruleSeparate,
  RuleType.keepTogether => l10n.ruleKeepTogether,
};

String _ruleDescription(RuleType type, AppLocalizations l10n) => switch (type) {
  RuleType.fixedSeat => l10n.ruleFixedSeatDescription,
  RuleType.frontZone => l10n.ruleFrontZoneDescription,
  RuleType.separate => l10n.ruleSeparateDescription,
  RuleType.keepTogether => l10n.ruleKeepTogetherDescription,
};
