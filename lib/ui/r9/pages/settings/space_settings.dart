import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';

import '../../../../data/local/database/app_database.dart';
import '../../../../domain/providers/database_provider.dart';
import '../../../../domain/providers/spaces_provider.dart';
import '../../../../l10n/r9_settings_strings.dart';
import '../../primitives.dart';
import '../../state.dart';
import '../../tokens.dart';
import 'settings_common.dart';

/// Settings · Spaces. Built-ins are displayed read-only; project spaces are
/// created, renamed and deleted here by the human. Agents have no MCP tool
/// for space lifecycle or moving tasks between spaces.
class R9SpaceSettings extends ConsumerWidget {
  const R9SpaceSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.r9s;
    final spacesAsync = ref.watch(spacesProvider);
    final todos = ref.watch(_allTodosProvider).valueOrNull ?? const <Todo>[];

    int openCount(String slug) => todos
        .where(
          (todo) =>
              todo.deletedAt == null &&
              (todo.spaceId ?? 'personal') == slug &&
              todo.status != 'COMPLETED' &&
              todo.status != 'CANCELLED',
        )
        .length;

    return R9SettingsScroll(
      children: [
        R9SettingsHeader(title: s.spacesTitle, intro: s.spacesIntro),
        R9SectionHead(label: s.mySpaces),
        R9SettingsAsyncBody<List<SpaceRecord>>(
          value: spacesAsync,
          onRetry: () => ref.invalidate(spacesProvider),
          builder: (spaces) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              R9SettingsCard(
                children: [
                  for (var i = 0; i < spaces.length; i++)
                    _SpaceRow(
                      space: spaces[i],
                      name: _spaceName(spaces[i], s),
                      description: _spaceDescription(spaces[i], s),
                      count: openCount(spaces[i].slug),
                      divider: i < spaces.length - 1,
                      onTap: isBuiltInSpaceSlug(spaces[i].slug)
                          ? null
                          : () => _openEditor(context, spaceId: spaces[i].id),
                      onDelete: isBuiltInSpaceSlug(spaces[i].slug)
                          ? null
                          : () => _confirmDelete(context, ref, spaces[i]),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: R9Button(
                  label: s.newSpace,
                  icon: Icons.add,
                  onPressed: () => _openEditor(context),
                ),
              ),
              const SizedBox(height: 12),
              R9SettingsNote(s.spaceBuiltInNote),
              const SizedBox(height: 8),
              R9SettingsNote(s.spaceAgentsNote),
            ],
          ),
        ),
      ],
    );
  }

  String _spaceName(SpaceRecord space, R9SettingsStrings s) {
    if (space.slug == 'personal') return s.spacePersonalName;
    if (space.slug == 'shared') return s.spaceSharedName;
    return space.name;
  }

  String? _spaceDescription(SpaceRecord space, R9SettingsStrings s) {
    if (space.slug == 'personal') return s.spacePersonalDesc;
    if (space.slug == 'shared') return s.spaceSharedDesc;
    return space.description;
  }

  void _openEditor(BuildContext context, {int? spaceId}) {
    showR9SettingsSheet<void>(
      context,
      title: spaceId == null ? context.r9s.newSpace : context.r9s.editSpace,
      children: [_SpaceEditor(spaceId: spaceId)],
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    SpaceRecord space,
  ) async {
    final s = context.r9s;
    final confirmed = await r9Confirm(
      context,
      title: s.delete,
      body: s.spaceDeleteBody(space.name),
      confirmLabel: s.delete,
      danger: true,
    );
    if (!confirmed || !context.mounted) return;
    try {
      await ref.read(deleteSpaceProvider)(space.id);
      final workspace = ref.read(r9WorkspaceProvider);
      if (workspace.spaceFilter == space.slug) {
        ref.read(r9WorkspaceProvider.notifier).setSpaceFilter(null);
      }
      if (!context.mounted) return;
      r9Toast(context, s.spaceDeleted(space.name));
    } catch (error) {
      debugPrint('settings: space delete failed: $error');
      if (context.mounted) r9Toast(context, s.error);
    }
  }
}

final _allTodosProvider = StreamProvider<List<Todo>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.select(db.todos).watch();
});

class _SpaceRow extends StatelessWidget {
  const _SpaceRow({
    required this.space,
    required this.name,
    required this.description,
    required this.count,
    required this.divider,
    required this.onTap,
    required this.onDelete,
  });

  final SpaceRecord space;
  final String name;
  final String? description;
  final int count;
  final bool divider;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final s = context.r9s;
    final builtIn = isBuiltInSpaceSlug(space.slug);
    return Container(
      decoration: BoxDecoration(
        border: divider ? Border(bottom: BorderSide(color: ds.lineSoft)) : null,
      ),
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          child: Row(
            children: [
              R9Dot(color: r9SettingsColor(space.color), size: 10),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: R9Type.fieldValue.copyWith(
                              fontSize: 13.5,
                              color: ds.ink,
                            ),
                          ),
                        ),
                        if (builtIn) ...[
                          const SizedBox(width: 6),
                          Text(
                            s.spaceBuiltIn,
                            style: R9Type.micro.copyWith(color: ds.faint),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      description == null || description!.isEmpty
                          ? '${space.slug} · ${s.spaceTaskCount(count)}'
                          : '${space.slug} · $description · ${s.spaceTaskCount(count)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: R9Type.micro.copyWith(color: ds.muted),
                    ),
                  ],
                ),
              ),
              if (onDelete != null)
                R9IconButton(
                  icon: Icons.delete_outline,
                  iconSize: 16,
                  tooltip: s.delete,
                  onPressed: onDelete,
                ),
              if (onTap != null)
                Icon(Icons.chevron_right, size: 12, color: ds.faint),
            ],
          ),
        ),
      ),
    );
  }
}

class _SpaceEditor extends ConsumerStatefulWidget {
  const _SpaceEditor({this.spaceId});

  final int? spaceId;

  @override
  ConsumerState<_SpaceEditor> createState() => _SpaceEditorState();
}

class _SpaceEditorState extends ConsumerState<_SpaceEditor> {
  late final TextEditingController _name;
  late final TextEditingController _slug;
  late final TextEditingController _description;
  late String _color;
  String? _error;
  bool _busy = false;
  bool _seeded = false;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController();
    _slug = TextEditingController();
    _description = TextEditingController();
    _color = r9SettingsColors.first;
  }

  @override
  void dispose() {
    _name.dispose();
    _slug.dispose();
    _description.dispose();
    super.dispose();
  }

  SpaceRecord? _current(List<SpaceRecord> spaces) {
    final id = widget.spaceId;
    if (id == null) return null;
    for (final space in spaces) {
      if (space.id == id) return space;
    }
    return null;
  }

  Future<void> _save(List<SpaceRecord> spaces) async {
    final s = context.r9s;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = s.spaceNameRequired);
      return;
    }
    if (name.length > 50) {
      setState(() => _error = s.spaceNameTooLong);
      return;
    }
    final lower = name.toLowerCase();
    final clash = spaces.any(
      (space) =>
          space.id != widget.spaceId && space.name.toLowerCase() == lower,
    );
    if (clash && widget.spaceId != null) {
      setState(() => _error = s.duplicateSpaceName);
      return;
    }
    final rawSlug = _slug.text.trim();
    if (widget.spaceId == null && rawSlug.isNotEmpty) {
      final normalized = normalizeSpaceSlug(rawSlug);
      if (normalized == null) {
        setState(() => _error = s.spaceSlugInvalid);
        return;
      }
      if (isBuiltInSpaceSlug(normalized)) {
        setState(() => _error = s.spaceSlugReserved);
        return;
      }
      if (spaces.any((space) => space.slug == normalized)) {
        setState(() => _error = s.spaceSlugTaken);
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (widget.spaceId == null) {
        await ref.read(createSpaceProvider)((
          name: name,
          slug: rawSlug.isEmpty ? null : rawSlug,
          description: _description.text,
        ), color: _color);
      } else {
        await ref.read(updateSpaceProvider)(
          widget.spaceId!,
          name: name,
          description: _description.text,
          color: _color,
        );
      }
      if (!mounted) return;
      final wasCreate = widget.spaceId == null;
      r9Toast(context, wasCreate ? s.spaceCreated(name) : s.spaceUpdated(name));
      Navigator.of(context).pop();
    } catch (error) {
      debugPrint('settings: space save failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error is ArgumentError ? s.spaceSlugTaken : s.error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.r9s;
    final ds = context.r9;
    final spaces =
        ref.watch(spacesProvider).valueOrNull ?? const <SpaceRecord>[];
    final space = _current(spaces);
    if (!_seeded) {
      if (widget.spaceId == null) {
        _seeded = true;
      } else if (space != null) {
        _seeded = true;
        _name.text = space.name;
        _slug.text = space.slug;
        _description.text = space.description ?? '';
        _color = space.color.toUpperCase();
      }
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        R9SettingsTextField(
          label: s.spaceName,
          controller: _name,
          hint: s.spaceNameHint,
          autofocus: true,
          onSubmitted: (_) => _save(spaces),
        ),
        if (widget.spaceId == null) ...[
          const SizedBox(height: 12),
          R9SettingsTextField(
            label: s.spaceSlug,
            controller: _slug,
            hint: s.spaceSlugHint,
          ),
        ] else if (space != null) ...[
          const SizedBox(height: 8),
          Text(
            '${s.spaceSlugLabel}: ${space.slug}',
            style: R9Type.meta.copyWith(color: ds.muted),
          ),
        ],
        const SizedBox(height: 12),
        R9SettingsTextField(
          label: s.spaceDescription,
          controller: _description,
          hint: s.spaceDescriptionHint,
        ),
        R9SectionHead(label: s.colorLabel),
        R9SettingsSwatches(
          selected: _color,
          onSelected: (hex) => setState(() => _color = hex),
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(_error!, style: R9Type.meta.copyWith(color: ds.danger)),
        ],
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            R9Button(
              label: s.cancel,
              variant: R9ButtonVariant.ghost,
              onPressed: () => Navigator.of(context).pop(),
            ),
            const SizedBox(width: 8),
            R9Button(
              label: widget.spaceId == null ? s.create : s.save,
              variant: R9ButtonVariant.primary,
              onPressed: _busy ? null : () => _save(spaces),
            ),
          ],
        ),
      ],
    );
  }
}
