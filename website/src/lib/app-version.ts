import pubspec from '../../../pubspec.yaml?raw';

const match = pubspec.match(/^version:\s*([^+\s]+)/m)?.[1];
if (!match) throw new Error('pubspec.yaml is missing an app version');

export const version = match;
