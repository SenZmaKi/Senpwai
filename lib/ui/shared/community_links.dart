import 'package:url_launcher/url_launcher.dart';

const discordInviteUrl = 'https://discord.gg/e9UxkuyDX2';
const subredditUrl = 'https://reddit.com/r/Senpwai';

Future<void> openExternalUrl(String url) async {
  final uri = Uri.parse(url);
  if (await canLaunchUrl(uri)) {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
