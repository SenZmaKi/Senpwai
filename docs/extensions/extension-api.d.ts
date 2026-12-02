// Type declarations for Senpwai extension API v1.
//
// Copy this file into an extension project and reference it from index.js
// (`/// <reference path="./extension-api.d.ts" />`) or a tsconfig "files"
// entry. It describes what lib/extensions/js/js_prelude.dart defines; see
// docs/extensions/api.md for the rules behind each field.

/** Any value that survives JSON.stringify. */
type Json =
  | string
  | number
  | boolean
  | null
  | Json[]
  | { [key: string]: Json };

// ── Data shapes ─────────────────────────────────────────────────────────────

interface Anime {
  /** Stable across sessions. Refreshing a saved download only has `id` and `title`. */
  id: string;
  title: string;
  altTitles?: string[];
  /** Release year; ranks matches whose titles score alike. */
  year?: number;
  /** Release season; ranks matches whose titles score alike. */
  season?: 'winter' | 'spring' | 'summer' | 'fall';
  /** Returned unchanged within a session; never persisted. */
  data?: Json;
}

interface Episode {
  /** Fractional numbers are treated as recaps and ignored. */
  number: number;
  id: string;
  data?: Json;
}

type Resolution = 144 | 240 | 360 | 480 | 720 | 1080 | 1440 | 2160 | 4320;

/** Audio language: Japanese or English. */
type Audio = 'ja' | 'en';

interface Link {
  /** Must identify the same variant on later calls; saved for refreshes. */
  id: string;
  /** Direct download URL. Without it the source's `resolveLink` is called. */
  url?: string;
  fileName?: string;
  /** Leave out when unknown; the app reads it from the probed file name. */
  resolution?: Resolution;
  /** Leave out when unknown; unknown audio counts as a fallback. */
  audio?: Audio;
  sizeBytes?: number;
  headers?: Record<string, string>;
  data?: Json;
}

interface ResolvedLink {
  url: string;
  /** Merged over the link's own headers. */
  headers?: Record<string, string>;
}

interface EpisodeRange {
  /** A hint; returning episodes outside the range is fine. */
  from: number;
  to: number;
}

interface Details {
  altTitles: string[];
}

interface TorrentResult {
  /** The release name; the app parses it for title, episode, quality and audio. */
  title: string;
  /** The `.torrent` file. It must be a downloadable URL and identifies the result. */
  torrentUrl: string;
  magnet?: string;
  sizeBytes: number;
  /** Milliseconds since the epoch. */
  publishedAt: number;
  seeders: number;
  leechers: number;
  downloads?: number;
}

// ── Source ──────────────────────────────────────────────────────────────────

/** A source that lists episodes and their download links. */
interface EpisodeSource {
  search(query: string, ctx: Context): Promise<Anime[]> | Anime[];
  details?(anime: Anime, ctx: Context): Promise<Details> | Details;
  episodes(
    anime: Anime,
    range: EpisodeRange,
    ctx: Context,
  ): Promise<Episode[]> | Episode[];
  links(anime: Anime, episode: Episode, ctx: Context): Promise<Link[]> | Link[];
  resolveLink?(link: Link, ctx: Context): Promise<ResolvedLink> | ResolvedLink;
}

/**
 * A torrent index, declared with the `torrentSearch` capability. The app
 * builds the queries, scores the results and picks files from the torrents.
 */
interface TorrentSource {
  /** The first page of results for `query`. */
  searchTorrents(query: string, ctx: Context): Promise<TorrentResult[]> | TorrentResult[];
}

type Source = EpisodeSource | TorrentSource;

interface ExtensionDefinition {
  /** Keyed by the source ids declared in manifest.json. */
  sources: Record<string, Source>;
}

// ── ctx ─────────────────────────────────────────────────────────────────────

type HttpMethod = 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE' | 'HEAD';

/** Cache tiers whose TTLs the user configures. */
type CachePolicy = 'none' | 'liveSearch' | 'catalogue' | 'reference';

interface HttpOptions {
  method?: HttpMethod;
  headers?: Record<string, string>;
  query?: Record<string, string | number | boolean>;
  /** Raw request body. */
  body?: string;
  /** Sent URL-encoded. */
  form?: Record<string, string>;
  /** Sent as JSON. */
  json?: Json;
  responseType?: 'text' | 'json';
  /** Defaults to 'none'. */
  cache?: CachePolicy;
  /** `false` skips the app's cookie jar. Browser hosts always use the WebView session. */
  cookies?: boolean;
  /** Return non-2xx responses instead of throwing. */
  allowErrorStatus?: boolean;
  /**
   * Browser hosts only. 'navigate' loads the URL as a page (GET) and returns
   * its HTML; 'submitForm' posts `form` as a real form submission (POST).
   */
  browserMode?: 'fetch' | 'navigate' | 'submitForm';
  /**
   * Required with 'submitForm': a regular expression matched against the
   * URL the form navigates to. A match is answered as a 302 whose `location`
   * header is that URL; any other destination rejects the request.
   */
  captureNavigation?: string;
}

interface HttpRequestOptions extends HttpOptions {
  url: string;
}

interface HttpResponse<Body = string> {
  status: number;
  /** True for 2xx. */
  ok: boolean;
  /** Final URL after redirects. */
  url: string;
  /** Lowercase names; repeated headers joined with ", ". */
  headers: Record<string, string>;
  body: Body;
}

interface Http {
  request(options: HttpRequestOptions & { responseType: 'json' }): Promise<HttpResponse<any>>;
  request(options: HttpRequestOptions): Promise<HttpResponse>;
  get(url: string, options: HttpOptions & { responseType: 'json' }): Promise<HttpResponse<any>>;
  get(url: string, options?: HttpOptions): Promise<HttpResponse>;
  post(url: string, options: HttpOptions & { responseType: 'json' }): Promise<HttpResponse<any>>;
  post(url: string, options?: HttpOptions): Promise<HttpResponse>;
}

/**
 * Field specs: 'sel' (text of the first match), '@attr' (own attribute),
 * 'sel@attr', and the pseudo attributes '@text' and '@html'.
 * A spec without a match yields null.
 */
type FieldSpecs = Record<string, string>;

interface SelectOptions<F extends FieldSpecs> {
  fields?: F;
  /** Include each element's outer HTML. */
  html?: boolean;
}

/** A parsed document or element. Handles are freed when the call ends. */
interface HtmlNode<F extends FieldSpecs = {}> {
  /** Trimmed text content. Empty for a document. */
  readonly text: string;
  readonly attrs: Record<string, string>;
  /** Only present when selected with `html: true`. */
  readonly html?: string;
  readonly fields: { [K in keyof F]: string | null };
  attr(name: string): string | null;
  select<G extends FieldSpecs = {}>(
    selector: string,
    options?: SelectOptions<G>,
  ): Promise<HtmlNode<G>[]>;
  selectFirst<G extends FieldSpecs = {}>(
    selector: string,
    options?: SelectOptions<G>,
  ): Promise<HtmlNode<G> | null>;
}

interface Html {
  parse(text: string): Promise<HtmlNode>;
}

interface AesDecryptOptions {
  mode: 'cbc' | 'ctr' | 'gcm';
  /** Base64. 16, 24 or 32 bytes. */
  key: string;
  /** Base64. */
  iv: string;
  /** Base64. For GCM, the last 16 bytes are the tag. */
  data: string;
}

interface Crypto {
  /** Hex digest of the UTF-8 encoded text. */
  digest(algorithm: 'md5' | 'sha1' | 'sha256' | 'sha512', text: string): Promise<string>;
  /** Plaintext decoded as UTF-8. */
  aesDecrypt(options: AesDecryptOptions): Promise<string>;
}

interface ParsedFileName {
  title: string | null;
  season: number | null;
  episode: number | null;
  resolution: Resolution | null;
  audio: Audio | null;
}

interface Media {
  /** Parses release file names the way the app does, in one round trip. */
  parseFileNames(names: string[]): Promise<ParsedFileName[]>;
}

type LogFunction = (message: string, metadata?: Record<string, Json>) => void;

interface Context {
  /** The user's values for the settings declared in manifest.json. */
  readonly settings: Readonly<Record<string, string | boolean>>;
  readonly http: Http;
  readonly html: Html;
  readonly crypto: Crypto;
  readonly media: Media;
  /** Cancelled with the call. */
  sleep(milliseconds: number): Promise<void>;
  /** True once the user cancelled; later ctx calls reject. */
  readonly cancelled: boolean;
  readonly log: {
    readonly fine: LogFunction;
    readonly info: LogFunction;
    readonly warning: LogFunction;
  };
}

// ── Globals ─────────────────────────────────────────────────────────────────

/** Call exactly once from index.js. */
declare function registerExtension(definition: ExtensionDefinition): void;

/** A scraping failure. Anything else an operation throws becomes one too. */
declare class SourceError extends Error {
  constructor(message: string, metadata?: Record<string, Json>);
  readonly metadata: Record<string, Json>;
}

/** A failure shown to the user as-is, e.g. "Not available in your region". */
declare class UserError extends Error {
  constructor(title: string, description?: string);
  readonly title: string;
  readonly description: string;
}

/**
 * What a rejected ctx call throws (`error.name === 'HostError'`, or
 * 'CancelledError' after cancellation). Rethrow it unchanged so the app sees
 * its original failure.
 */
interface HostError extends Error {
  readonly name: 'HostError' | 'CancelledError';
}

declare function atob(data: string): string;
declare function btoa(data: string): string;
