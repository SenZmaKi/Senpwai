import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:senpwai/extensions/extension_repositories.dart';
import 'package:senpwai/extensions/extensions_notifier.dart';
import 'package:senpwai/ui/components/toast.dart';
import 'package:senpwai/ui/pages/extensions_page/repository_kind.dart';
import 'package:senpwai/ui/pages/settings_page/settings_tile.dart';

/// Adds a repository from GitHub (owner and name) or from a URL.
class AddRepositoryCard extends ConsumerStatefulWidget {
  const AddRepositoryCard({super.key});

  @override
  ConsumerState<AddRepositoryCard> createState() => _AddRepositoryCardState();
}

class _AddRepositoryCardState extends ConsumerState<AddRepositoryCard> {
  final _owner = TextEditingController();
  final _repo = TextEditingController();
  final _url = TextEditingController();
  var _kind = RepositoryKind.github;
  var _adding = false;
  String? _error;

  @override
  void dispose() {
    _owner.dispose();
    _repo.dispose();
    _url.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    setState(() {
      _adding = true;
      _error = null;
    });
    try {
      final repository = switch (_kind) {
        RepositoryKind.github => GitHubRepository(
          owner: _owner.text,
          repo: _repo.text,
        ),
        RepositoryKind.url => UrlRepository.parse(_url.text),
      };
      await ref
          .read(ExtensionsNotifier.provider.notifier)
          .addRepository(repository);
      if (!mounted) return;
      _owner.clear();
      _repo.clear();
      _url.clear();
      AppToast.showInfo(context, title: 'Added ${repository.label}');
    } on ExtensionRepositoryException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 560;
    final fields = switch (_kind) {
      RepositoryKind.github => Flex(
        direction: narrow ? Axis.vertical : Axis.horizontal,
        children: [
          _expand(narrow, _field(_owner, 'Owner', 'senpwai-sources')),
          SizedBox(width: narrow ? 0 : 8, height: narrow ? 8 : 0),
          _expand(narrow, _field(_repo, 'Repository', 'extensions')),
        ],
      ),
      RepositoryKind.url => _field(
        _url,
        'Repository URL',
        'https://example.com/extensions/index.json',
      ),
    };
    return SettingsGroupCard(
      title: 'Add Repository',
      icon: Icons.add_link_rounded,
      description:
          'A repository lists extensions in Senpwai\'s extension repository '
          'format. GitHub repositories are read from their default branch.',
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _KindDropdown(
                    kind: _kind,
                    onChanged: _adding
                        ? null
                        : (kind) => setState(() {
                            _kind = kind;
                            _error = null;
                          }),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: _adding ? null : () => unawaited(_add()),
                    icon: _adding
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.add_rounded),
                    label: Text(_adding ? 'Checking…' : 'Add'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              fields,
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _expand(bool narrow, Widget child) =>
      narrow ? child : Expanded(child: child);

  Widget _field(TextEditingController controller, String label, String hint) =>
      TextField(
        controller: controller,
        enabled: !_adding,
        autocorrect: false,
        keyboardType: TextInputType.url,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (_) => unawaited(_add()),
      );
}

class _KindDropdown extends StatelessWidget {
  final RepositoryKind kind;
  final ValueChanged<RepositoryKind>? onChanged;

  const _KindDropdown({required this.kind, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return DropdownButtonHideUnderline(
      child: DropdownButton<RepositoryKind>(
        value: kind,
        borderRadius: BorderRadius.circular(10),
        items: [
          for (final option in RepositoryKind.values)
            DropdownMenuItem(
              value: option,
              child: Row(
                children: [
                  RepositoryKindIcon(kind: option),
                  const SizedBox(width: 8),
                  Text(option.label),
                ],
              ),
            ),
        ],
        onChanged: onChanged == null
            ? null
            : (value) {
                if (value != null) onChanged!(value);
              },
      ),
    );
  }
}
