import 'package:flutter/material.dart';
import 'package:senpwai/extensions/extension_repositories.dart';

enum RepositoryKind {
  github('GitHub'),
  url('URL');

  final String label;

  const RepositoryKind(this.label);
}

/// The GitHub mark for GitHub repositories, a link for the rest.
class RepositoryKindIcon extends StatelessWidget {
  final ExtensionRepository? repository;
  final RepositoryKind? kind;
  final double size;

  const RepositoryKindIcon({
    super.key,
    this.repository,
    this.kind,
    this.size = 18,
  });

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurface;
    final github =
        kind == RepositoryKind.github || repository is GitHubRepository;
    return github
        ? Image.asset(
            'assets/images/link_icons/github.png',
            width: size,
            height: size,
            color: color,
            colorBlendMode: BlendMode.srcIn,
            semanticLabel: 'GitHub',
          )
        : Icon(Icons.link_rounded, size: size, color: color);
  }
}
