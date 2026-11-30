import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:senpwai/extensions/extension_repositories.dart';
import 'package:senpwai/extensions/extensions_notifier.dart';
import 'package:senpwai/ui/pages/extensions_page/install_all_toast.dart';
import 'package:senpwai/ui/pages/extensions_page/repository_kind.dart';
import 'package:senpwai/ui/pages/settings_page/settings_tile.dart';

/// Adds an extension repository from GitHub (owner and name) or from a URL
/// and installs everything it lists. Pasting a GitHub link into any field
/// fills in the owner and name, switching to GitHub if needed.
class AddRepositoryCard extends ConsumerStatefulWidget {
  const AddRepositoryCard({super.key});

  @override
  ConsumerState<AddRepositoryCard> createState() => _AddRepositoryCardState();
}

class _AddRepositoryCardState extends ConsumerState<AddRepositoryCard> {
  final _owner = TextEditingController();
  final _repo = TextEditingController();
  final _url = TextEditingController();
  final _previousText = <TextEditingController, String>{};
  var _kind = RepositoryKind.github;
  var _adding = false;
  String? _notice;
  String? _error;

  @override
  void dispose() {
    _owner.dispose();
    _repo.dispose();
    _url.dispose();
    super.dispose();
  }

  void _onChanged(TextEditingController controller, String text) {
    final previous = _previousText[controller] ?? '';
    _previousText[controller] = text;
    // Only react to pastes, so typing a link by hand isn't cut off midway.
    final pasted = text.length - previous.length > 1;
    final github = pasted ? GitHubRepository.tryParse(text) : null;
    if (github == null) {
      if (_notice != null || _error != null) {
        setState(() => _notice = _error = null);
      }
      return;
    }
    _fill(github);
  }

  void _fill(GitHubRepository github) {
    final switched = _kind != RepositoryKind.github;
    _owner.text = github.owner;
    _repo.text = github.repo;
    _url.clear();
    _previousText
      ..[_owner] = github.owner
      ..[_repo] = github.repo
      ..[_url] = '';
    setState(() {
      _kind = RepositoryKind.github;
      _error = null;
      _notice = switched
          ? 'That\'s a GitHub repository, so we switched to GitHub.'
          : 'Filled in ${github.label} from the link.';
    });
  }

  /// A typed link (not pasted) is still read as GitHub when it is one.
  ExtensionRepository _repository() {
    final typedLink = GitHubRepository.tryParse(
      _kind == RepositoryKind.url ? _url.text : _owner.text,
    );
    if (typedLink != null) return typedLink;
    return switch (_kind) {
      RepositoryKind.github => GitHubRepository(
        owner: _owner.text,
        repo: _repo.text,
      ),
      RepositoryKind.url => UrlRepository.parse(_url.text),
    };
  }

  Future<void> _add() async {
    if (_adding) return;
    setState(() {
      _adding = true;
      _notice = _error = null;
    });
    try {
      final repository = _repository();
      final result = await ref
          .read(ExtensionsNotifier.provider.notifier)
          .addRepository(repository);
      if (!mounted) return;
      for (final controller in [_owner, _repo, _url]) {
        controller.clear();
      }
      _previousText.clear();
      showInstallAllToast(context, repository, result);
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
    final narrow = MediaQuery.sizeOf(context).width < 560;
    final github = _kind == RepositoryKind.github;
    return SettingsGroupCard(
      title: 'Add Extensions',
      icon: Icons.add_link_rounded,
      description:
          'Paste the GitHub link of an extension repository. Every '
          'extension it lists gets installed.',
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<RepositoryKind>(
                segments: [
                  for (final kind in RepositoryKind.values)
                    ButtonSegment(
                      value: kind,
                      icon: RepositoryKindIcon(kind: kind, size: 16),
                      label: Text(kind.label),
                    ),
                ],
                selected: {_kind},
                showSelectedIcon: false,
                onSelectionChanged: _adding
                    ? null
                    : (selection) => setState(() {
                        _kind = selection.single;
                        _notice = _error = null;
                      }),
              ),
              const SizedBox(height: 14),
              if (github)
                Flex(
                  direction: narrow ? Axis.vertical : Axis.horizontal,
                  children: [
                    _expand(narrow, _field(_owner, 'Owner', 'username')),
                    if (narrow) const SizedBox(height: 10) else const _Slash(),
                    _expand(narrow, _field(_repo, 'Repository', 'extensions')),
                  ],
                )
              else
                _field(
                  _url,
                  'Extensions URL',
                  'https://example.com/extensions/index.json',
                ),
              const SizedBox(height: 10),
              _Hint(
                icon: _error != null
                    ? Icons.error_outline_rounded
                    : _notice != null
                    ? Icons.check_circle_rounded
                    : Icons.content_paste_rounded,
                text:
                    _error ??
                    _notice ??
                    (github
                        ? 'Tip: paste a link like github.com/owner/repo into '
                              'either field and we\'ll fill in both.'
                        : 'Link to an extensions index.json or the folder '
                              'holding one. '
                              'GitHub links switch to GitHub automatically.'),
                tone: _error != null
                    ? _HintTone.error
                    : _notice != null
                    ? _HintTone.success
                    : _HintTone.muted,
              ),
              const SizedBox(height: 14),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: Size(narrow ? double.infinity : 140, 44),
                  ),
                  onPressed: _adding ? null : () => unawaited(_add()),
                  icon: _adding
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.add_rounded),
                  label: Text(_adding ? 'Installing…' : 'Add extensions'),
                ),
              ),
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
        enableSuggestions: false,
        keyboardType: TextInputType.url,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
        onChanged: (text) => _onChanged(controller, text),
        onSubmitted: (_) => unawaited(_add()),
      );
}

class _Slash extends StatelessWidget {
  const _Slash();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Text(
        '/',
        style: theme.textTheme.titleLarge?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.35),
          fontWeight: FontWeight.w300,
        ),
      ),
    );
  }
}

enum _HintTone { muted, success, error }

class _Hint extends StatelessWidget {
  final IconData icon;
  final String text;
  final _HintTone tone;

  const _Hint({required this.icon, required this.text, required this.tone});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = switch (tone) {
      _HintTone.muted => theme.colorScheme.onSurfaceVariant,
      _HintTone.success => theme.colorScheme.primary,
      _HintTone.error => theme.colorScheme.error,
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 16, color: color),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.topLeft,
              children: [...previous, ?current],
            ),
            child: Text(
              text,
              key: ValueKey(text),
              style: theme.textTheme.bodySmall?.copyWith(
                color: color,
                height: 1.35,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
