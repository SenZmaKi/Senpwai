import 'package:senpwai/extensions/js/extension_manifest.dart';
import 'package:senpwai/extensions/js/js_prelude.dart';

/// A generic extension for a fake site served by the tests. `baseUrl` points
/// it at the test server.
ExtensionManifest fixtureManifest({
  List<String> hosts = const ['127.0.0.1'],
  List<String> browserHosts = const [],
  List<String> capabilities = const [],
}) => ExtensionManifest.fromJson({
  'id': 'fixture',
  'name': 'Fixture',
  'version': '1.0.0',
  'apiVersion': jsExtensionApiVersion,
  'hosts': hosts,
  'browserHosts': browserHosts,
  'sources': [
    {
      'id': 'site',
      'name': 'Fixture Site',
      'maxConcurrentEpisodes': 2,
      'capabilities': capabilities,
    },
  ],
  'settings': [
    {
      'key': 'baseUrl',
      'type': 'text',
      'label': 'Base URL',
      'default': 'http://127.0.0.1',
    },
    // Links declare no quality, so it is read from the probed file.
    {
      'key': 'undeclaredQuality',
      'type': 'toggle',
      'label': 'Undeclared quality',
      'default': false,
    },
    // The Japanese link is an undeclared 720p; only a dub has 1080p.
    {
      'key': 'dubOnlyAt1080',
      'type': 'toggle',
      'label': 'Dub only at 1080p',
      'default': false,
    },
    // The 1080p link keeps its id but now declares 720p.
    {'key': 'relabel', 'type': 'toggle', 'label': 'Relabel', 'default': false},
  ],
});

const fixtureBundle = r'''
const base = (ctx) => ctx.settings.baseUrl;

registerExtension({
  sources: {
    site: {
      async search(query, ctx) {
        const response = await ctx.http.get(`${base(ctx)}/search`, {
          query: { q: query },
        });
        const doc = await ctx.html.parse(response.body);
        const rows = await doc.select('.result', {
          fields: { title: 'a', href: 'a@href' },
        });
        return rows.map((row) => ({
          id: row.fields.href.split('/').pop(),
          title: row.fields.title,
        }));
      },

      async details(anime, ctx) {
        const response = await ctx.http.get(`${base(ctx)}/anime/${anime.id}`);
        const doc = await ctx.html.parse(response.body);
        const alt = await doc.selectFirst('.alt');
        return { altTitles: alt ? alt.text.split(',').map((t) => t.trim()) : [] };
      },

      async episodes(anime, range, ctx) {
        const response = await ctx.http.get(
          `${base(ctx)}/anime/${anime.id}/episodes`,
          { responseType: 'json' },
        );
        return response.body.map((e) => ({ number: e.n, id: e.key }));
      },

      async links(anime, episode, ctx) {
        if (ctx.settings.dubOnlyAt1080) {
          return [
            {
              id: `${episode.id}.720p`,
              audio: 'ja',
              url: `${base(ctx)}/files/${episode.id}.720p.mp4`,
            },
            {
              id: `${episode.id}.dub`,
              resolution: 1080,
              audio: 'en',
              url: `${base(ctx)}/files/${episode.id}.dub.1080p.mp4`,
            },
          ];
        }
        if (ctx.settings.undeclaredQuality) {
          return ['720p', '1080p'].map((quality) => ({
            id: `${episode.id}.${quality}`,
            audio: 'ja',
            url: `${base(ctx)}/files/${episode.id}.${quality}.mp4`,
          }));
        }
        return [
          {
            id: `${episode.id}-720`,
            resolution: 720,
            audio: 'ja',
            url: `${base(ctx)}/files/${episode.id}-720.mp4`,
          },
          {
            id: `${episode.id}-1080`,
            resolution: ctx.settings.relabel ? 720 : 1080,
            audio: 'ja',
            fileName: `[Fixture] Show - ${String(episode.number).padStart(2, '0')} [1080p].mp4`,
            data: { token: episode.id },
          },
        ];
      },

      async resolveLink(link, ctx) {
        const signature = await ctx.crypto.digest('md5', link.data.token);
        return {
          url: `${base(ctx)}/files/${link.data.token}-1080.mp4?sig=${signature}`,
          headers: { Referer: base(ctx) },
        };
      },

      // Test-only operations.
      async digest(text, ctx) {
        return ctx.crypto.digest('sha256', text);
      },
      async aes(options, ctx) {
        return ctx.crypto.aesDecrypt(options);
      },
      async parse(html, ctx) {
        const doc = await ctx.html.parse(html);
        const rows = await doc.select('li', {
          fields: { name: 'b', link: 'a@href', own: '@data-n', missing: 'i' },
        });
        const nested = await rows[0].select('b');
        return { rows: rows.map((r) => r.fields), nested: nested[0].text };
      },
      async badNode(_, ctx) {
        const doc = await ctx.html.parse('<p></p>');
        // Reaches the host with a node id that does not exist.
        return doc.select.call({ _call: doc._call, _node: 999 }, 'p');
      },
      async fetch(url, ctx) {
        return (await ctx.http.get(url)).status;
      },
      async parseNames(names, ctx) {
        return ctx.media.parseFileNames(names);
      },
      async submit(url, ctx) {
        return (await ctx.http.post(url, {
          form: { a: '1' },
          browserMode: 'submitForm',
          captureNavigation: '.*',
        })).status;
      },
      async malformedMetadata() {
        throw new SourceError('bad', 'not a map');
      },
      async unreadableError() {
        const error = new Error('x');
        Object.defineProperty(error, 'metadata', {
          get() {
            throw new Error('nope');
          },
        });
        throw error;
      },
      async cyclicValue() {
        const value = {};
        value.self = value;
        return value;
      },
      never() {
        return new Promise(() => {});
      },
      async userError() {
        throw new UserError('Region locked', 'Not available here.');
      },
      async sourceError() {
        throw new SourceError('Layout changed', { page: 'search' });
      },
      async swallowed(_, ctx) {
        try {
          await ctx.http.get('https://undeclared.example/');
        } catch (error) {
          return error.name;
        }
      },
      async sleep(milliseconds, ctx) {
        await ctx.sleep(milliseconds);
        return 'woke';
      },
      spin() {
        for (;;) {}
      },
      echo(value) {
        return value;
      },
    },
  },
});
''';
