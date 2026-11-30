import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:senpwai/extensions/extension_repositories.dart';
import 'package:senpwai/extensions/extensions_notifier.dart';
import 'package:senpwai/ui/components/discord_community_callout.dart';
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
    final parsed = pasted ? GitHubRepository.tryParse(text) : null;
    if (parsed == null) {
      if (_notice != null || _error != null) {
        setState(() => _notice = _error = null);
      }
      return;
    }
    _fill(parsed);
  }

  /// Fills the fields from a pasted GitHub link: owner and name for a
  /// repository root, or the raw address for a folder or branch.
  void _fill(ExtensionRepository parsed) {
    final kind = parsed is GitHubRepository
        ? RepositoryKind.github
        : RepositoryKind.url;
    final switched = _kind != kind;
    final (owner, repo, url) = switch (parsed) {
      GitHubRepository(:final owner, :final repo) => (owner, repo, ''),
      _ => ('', '', parsed.label),
    };
    _owner.text = owner;
    _repo.text = repo;
    _url.text = url;
    _previousText
      ..[_owner] = owner
      ..[_repo] = repo
      ..[_url] = url;
    setState(() {
      _kind = kind;
      _error = null;
      _notice = switch ((kind, switched)) {
        (RepositoryKind.github, true) =>
          'That\'s a GitHub repository, so we switched to GitHub.',
        (RepositoryKind.github, false) =>
          'Filled in ${parsed.label} from the link.',
        (RepositoryKind.url, _) =>
          'That link points into a folder or branch, so we\'ll read it '
              'from there.',
      };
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
    final addButton = FilledButton.icon(
      style: FilledButton.styleFrom(
        minimumSize: Size(narrow ? double.infinity : 0, 48),
      ),
      onPressed: _adding ? null : () => unawaited(_add()),
      icon: _adding
          ? const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.add_rounded),
      label: Text(_adding ? 'Installing…' : 'Add'),
    );
    final fields = github
        ? Flex(
            direction: narrow ? Axis.vertical : Axis.horizontal,
            children: [
              _expand(narrow, _field(_owner, 'Owner', 'username')),
              if (narrow) const SizedBox(height: 10) else const _Slash(),
              _expand(narrow, _field(_repo, 'Repository', 'extensions')),
            ],
          )
        : _field(_url, 'Extensions URL', 'https://example.com/index.json');
    final hint = _Hint(
      icon: _error != null
          ? Icons.error_outline_rounded
          : _notice != null
          ? Icons.check_circle_rounded
          : Icons.content_paste_rounded,
      text:
          _error ??
          _notice ??
          (github
              ? 'Paste a link like github.com/owner/repo into either field '
                    'to fill both.'
              : 'Link to an index.json, or the folder that holds one.'),
      tone: _error != null
          ? _HintTone.error
          : _notice != null
          ? _HintTone.success
          : _HintTone.muted,
    );
    return SettingsGroupCard(
      title: 'Add Extensions',
      icon: Icons.add_link_rounded,
      description:
          'Paste an extension repository\'s link and every extension in '
          'it gets installed.',
      headerTrailing: SegmentedButton<RepositoryKind>(
        style: const ButtonStyle(visualDensity: VisualDensity.compact),
        segments: [
          for (final kind in RepositoryKind.values)
            ButtonSegment(
              value: kind,
              icon: RepositoryKindIcon(kind: kind, size: 16),
              label: narrow ? null : Text(kind.label),
              tooltip: kind.label,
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
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (narrow) ...[
                fields,
                const SizedBox(height: 10),
                addButton,
              ] else
                Row(
                  children: [
                    Expanded(child: fields),
                    const SizedBox(width: 10),
                    addButton,
                  ],
                ),
              const SizedBox(height: 10),
              hint,
            ],
          ),
        ),
        const DiscordCommunityLink(),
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
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 16, color: color),
        ),
        const SizedBox(width: 8),
        Flexible(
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
