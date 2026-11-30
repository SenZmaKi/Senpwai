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
    if (!github) return Icon(Icons.link_rounded, size: size, color: color);
    // The asset is a white mark on an opaque black disc: paint the disc in
    // [color] and turn the white mark transparent so it stays cut out.
    return ColorFiltered(
      colorFilter: ColorFilter.matrix([
        0, 0, 0, 0, color.r * 255, //
        0, 0, 0, 0, color.g * 255, //
        0, 0, 0, 0, color.b * 255, //
        -0.2126, -0.7152, -0.0722, 1, 0,
      ]),
      child: Image.asset(
        'assets/images/link_icons/github.png',
        width: size,
        height: size,
        semanticLabel: 'GitHub',
      ),
    );
  }
}
