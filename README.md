# one_request

HTTP, optional WebSockets, optional Server-Sent Events, optional connectivity notices, and an optional offline request queue for Flutter. One import. Every feature can be skipped, replaced, or turned off from the consuming app.

Works on **Android, iOS, web, Windows, macOS, and Linux**.

```yaml
dependencies:
  one_request: ^3.1.1
```

```dart
import 'package:one_request/one_request.dart';
```

Add only `one_request`. Import `package:one_request/one_request.dart` and use the types from there. `ResponseType` is this package’s enum (`json` / `bytes` / `stream` / `plain`).

| You can use | You can skip / turn off |
|---|---|
| `request<T>()` (throws) | Use `send<T>()` (`Either`) instead |
| `send<T>()` + `fold` | Use `request<T>()` instead |
| Loading overlay via `wrap()` | Own `MaterialApp.builder`; `enableLoader: false` |
| JWT `setAuth` | Own headers / interceptors; `clearAuth()` |
| WebSocket `socket()` | Don’t call it; or `enableWebSocket: false` |
| Connectivity snackbar / popover / banner | Don’t call `setConnectivity`; or `clearConnectivity()` / `ui: none` / custom `builder` |
| Default REST error parser | `setErrorHandler` / `clearErrorHandler()` |
| Logging | Off by default |
| Cache, retries, batch | Off / zero by default |
| Progress callbacks, `cancelKey`, `parser` | Per call; unused = no overhead |
| Shorthand `get` / `post` / `put` / `patch` / `delete` | Use `send` / `request` instead |
| In-flight GET dedup | Off by default |
| Cache TTL / `CacheStrategy` | Off unless `useCache` / `cacheStrategy` |
| SSE `sse()` | Don't call it; or `enableSse: false` |
| Offline queue `queueIfOffline` | Off until `setOfflineQueue()` / `enableOfflineQueue: true` |

---

## Quick start

Everything except the request itself is optional.

```dart
void main() {
  OneRequest.configure(
    baseUrl: 'https://api.example.com',
    enableErrorLogger: true,
    enableResponseLogger: true,
    enableLoader: true,
    enableErrorOverlay: false,
    enableSuccessOverlay: false,
  );

  runApp(MaterialApp(
    builder: OneRequest.wrap(),
    home: const HomePage(),
  ));
}
```

### `request` — data or `RequestException`

```dart
final api = OneRequest();

try {
  final data = await api.request<Map<String, dynamic>>(
    url: '/users/me',
    method: RequestType.GET,
    unwrap: true, // pull nested { "data": ... }
  );
} on RequestException catch (e) {
  debugPrint(e.message);
  debugPrint(e.code);
}
```

### `send` — `Either<String, T>`

`Left` is the error string. `Right` is the data.

```dart
final result = await api.send<Map<String, dynamic>>(
  url: '/users/me',
  method: RequestType.GET,
);

result.fold(
  ifRight: (data) => debugPrint('ok $data'),
  ifLeft: (error) => debugPrint('error $error'),
);
```

---

## `configure` — every field optional

Omit a field to leave the current value unchanged. `resetConfig()` restores package defaults.

| Argument | Default | What it does |
|---|---|---|
| `baseUrl` | `null` | Default prefix for **relative** HTTP and `ws` paths. Absolute `http(s)://` / `ws(s)://` URLs are never prefixed. Per-service clients use `OneRequest(baseUrl: …)` instead. |
| `headers` | `null` | Global headers (per-call `header` wins) |
| `interceptors` | `null` | Replaces globally attached interceptors |
| `enableLoader` | `true` | Global loading overlay |
| `enableErrorOverlay` | `true` | Global error overlay |
| `enableSuccessOverlay` | `true` | Global success overlay |
| `enableLogger` | — | Legacy: both error + response logs |
| `enableErrorLogger` | `false` | 4xx / 5xx / exceptions |
| `enableResponseLogger` | `false` | 2xx / 3xx |
| `sanitizeErrorMessages` | `true` | Strip client noise from messages |
| `maxErrorMessageLength` | `220` | Truncate overlay / `Left` text |
| `showStatusCodeInError` | `false` | Prefix `[status]` on messages |
| `defaultTimeoutSeconds` | `60` | Per-request `timeout` overrides |
| `defaultMaxRetries` | `0` | Per-request `maxRetries` overrides |
| `defaultRetryDelay` | `1s` | Per-request `retryDelay` overrides |
| `defaultMaxRedirects` | `1` | Per-request `maxRedirects` overrides |
| `defaultUseCache` | `false` | GET memory cache; per-request `useCache` |
| `enableWebSocket` | `true` | Kill switch; nothing connects until `socket()` |
| `wsAutoReconnect` | `false` | Default for new sockets |
| `wsEncodeJson` | `true` | Encode `Map`/`List` as JSON strings |
| `wsDecodeJson` | `true` | Decode incoming `{...}` / `[...]` |
| `wsMaxReconnectAttempts` | `5` | `0` = unlimited when reconnect is on |
| `wsReconnectDelay` | `2s` | Delay between reconnects |
| `enableConnectivity` | `false` | Opt into connectivity notices |
| `connectivityUi` | `snackbar` | `snackbar` / `banner` / `popover` / `none` |
| `showOfflineNotice` | `true` | Show when going/staying offline |
| `showOnlineNotice` | `true` | Brief “back online” (snackbar) |
| `offlineMessage` | `No internet connection` | Copy |
| `onlineMessage` | `Back online` | Copy |
| `connectivityNoticeDuration` | `4s` | Online snack duration |
| `silent` | — | `true` turns loader + error + success overlays off; explicit overlay flags in the same call win |
| `defaultDeduplicateInFlight` | `false` | Share identical concurrent GETs |
| `defaultCacheTtl` | `null` (no expiry) | Default TTL for cached GET responses |
| `maxCacheEntries` | `100` | LRU cap on the in-memory GET cache |
| `defaultCacheStrategy` | `cacheFirst` | Strategy used when `useCache: true` and no `cacheStrategy` is passed |
| `enableSse` | `true` | Kill switch; nothing connects until `sse()` |
| `sseAutoReconnect` | `false` | Default for new SSE streams |
| `sseReconnectDelay` | `2s` | Delay between SSE reconnects |
| `sseMaxReconnectAttempts` | `5` | `0` = unlimited when reconnect is on |
| `sseDecodeJson` | `true` | Decode JSON event `data` into `SseEvent.json` |
| `enableOfflineQueue` | `false` | Opt into the offline request queue |
| `offlineQueueMaxSize` | `50` | Oldest entries drop when the queue is full |
| `offlineQueueAutoReplay` | `true` | Replay automatically when connectivity comes back |

Helpers with the same knobs: `setOverlaySettings`, `setLoggerEnabled`, `setErrorLoggerEnabled`, `setResponseLoggerEnabled`, `getOverlaySettings`, `isLoggerEnabled`, `isErrorLoggerEnabled`, `isResponseLoggerEnabled`.

---

## Per-request HTTP

`send` and `request` accept:

| Argument | Notes |
|---|---|
| `url`, `method` | Required. `GET` / `POST` / `PUT` / `PATCH` / `DELETE` |
| `body`, `queryParameters` | JSON map, or `formData: true` |
| `header` | Merged over global headers |
| `contentType` | `json` / `stream` / `bytes` / `text` |
| `responsetype` | `json` / `bytes` / `stream` / `plain` |
| `timeout`, `maxRedirects` | Seconds / count |
| `maxRetries`, `retryDelay` | Transient timeouts |
| `useCache` | GET only, in-memory |
| `loader`, `resultOverlay` | AND with global overlay flags |
| `innerData` / `innderData` | Nested `{ "data": ... }` |
| `unwrap` | `request()` only; same envelope |
| `cancelToken` | `CancelToken` from the one_request import |
| `interceptors` | Extra interceptors for this call |
| `formData` | `FormData.fromMap` |
| `onSendProgress`, `onReceiveProgress` | Upload / download progress `(count, total)` |
| `cancelKey`, `cancelPrevious` | Cancel by key; `cancelPrevious` drops the earlier request with the same key |
| `parser` | `T Function(dynamic data)` after `innerData` / `unwrap` |
| `cacheStrategy`, `cacheTtl`, `onCacheRevalidated` | GET cache behavior (see Cache) |
| `queueIfOffline` | Queue when the offline queue is enabled and the device/network is down |

Shared client: `OneRequest.client` (prefer `send` / `request` / `setAuth`). `OneRequest.clearCache()` dumps GET cache.

---

## Multiple services (multiple instances)

`configure(baseUrl:)` is only the **default** prefix. One app can talk to several hosts.

- **HTTP:** `OneRequest(baseUrl: 'https://shop.example.com')` vs `OneRequest(baseUrl: 'https://pay.example.com')`. Each instance prefixes its own relative paths. Omit `baseUrl` on the constructor to keep using `configure`.
- **Sockets:** every `socket()` / `openSocket()` call is a **new** `OneSocket`. Hold as many as you need. Pass `wss://other.host/path` (or `https://…`) to ignore HTTP `baseUrl`, or pass `baseUrl:` on that call / use `client.openSocket`.
- **Absolute URLs** on `send` / `request` / `socket` always win — they are not concatenated onto any base.

```dart
final shop = OneRequest(baseUrl: 'https://shop.example.com');
final pay = OneRequest(baseUrl: 'https://pay.example.com');

await shop.request<Map<String, dynamic>>(
  url: '/orders',
  method: RequestType.GET,
);
await pay.send<Map<String, dynamic>>(
  url: '/charge',
  method: RequestType.POST,
  body: {'amount': 10},
);

// Same HTTP default, different live host:
final chat = OneRequest.socket(url: '/ws/chat'); // → configure/instance base
final live = OneRequest.socket(url: 'wss://live.example.com/feed');
final alerts = pay.openSocket(url: '/ws/alerts'); // pay's base → wss://pay…/ws/alerts

await Future.wait([chat.ready, live.ready, alerts.ready]);
```

`OneRequest.socket(url: '/ws', baseUrl: 'https://realtime.example.com')` overrides without creating an HTTP client.

```dart
await api.request<List<int>>(
  url: '/invoice.pdf',
  method: RequestType.GET,
  responsetype: ResponseType.bytes,
  loader: false,
  resultOverlay: false,
  timeout: 30,
  maxRetries: 1,
);
```

---

## JWT (optional)

Skip this if you already attach headers. `clearAuth()` removes it.

```dart
OneRequest.setAuth(
  getAccessToken: () => storage.read('access_token'),
  getRefreshToken: () => storage.read('refresh_token'),
  saveTokens: (access, refresh) async { /* persist */ },
  refreshPath: '/auth/token/refresh/',
  skipPathContains: const ['/auth/token'],
  headerName: 'Authorization',
  headerPrefix: 'Bearer ',
  onRefreshFailed: () async { /* logout */ },
);
```

---

## Loading UI (optional)

```dart
MaterialApp(builder: OneRequest.wrap()); // loading overlay + connectivity host
OneRequest.initLoading;                  // same as wrap()
OneRequest.wrap((context, child) {       // compose your overlay
  return Stack(children: [child!, const MyBanner()]);
});
OneRequest.loadingconfig(                // colors / indicator / mask
  progressColor: Colors.white,
  backgroundColor: Colors.black,
);
LoadingStuff.setCustomBuilders(          // replace loader / error widgets
  loadingBuilder: (context, status) => const Spinner(),
  errorBuilder: (context, message) => Text(message),
  localization: (msg) => msg,
);
OneRequest.loadingWidget(status: 'Saving');
await OneRequest.dismissLoading;
```

Skip `wrap()` if you do not want the built-in loading overlay. Connectivity default UI then needs `connectivityOverlay` (below) or your own `onChanged` / `builder`.

---

## Uploads

Bytes work on **every** platform (including web):

```dart
final api = OneRequest();
await api.request<Map<String, dynamic>>(
  url: '/upload',
  method: RequestType.POST,
  formData: true,
  body: {
    'file': api.fileFromByte(filebyte: bytes),
  },
);
```

`file()` and `fileFromPath()` need `dart:io` (mobile/desktop). Guard with `hasDartIo` if you share code with web. `fileFormString` is also available.

---

## Errors and overlays

Django-style bodies (`error`, `detail`, `details`, `code`, `data`) are parsed by default.

```dart
OneRequest.setErrorHandler(handler: myParser); // replace
OneRequest.setErrorHandler(logger: myLog);     // keep parser
OneRequest.clearErrorHandler();                // off
OneRequest.resetErrorHandler();                // package default

await api.send(
  url: '/silent',
  method: RequestType.GET,
  loader: false,
  resultOverlay: false,
);
```

`RequestException` fields: `message`, `code`, `data`, `statusCode`, `url`. Helpers: `RestErrorParser.handler`, `RestErrorParser.messageFromBody`, `unwrapPayload`.

---

## Batch, cache, retries

```dart
final results = await OneRequest.batch<Map<String, dynamic>>([
  {'url': '/a', 'method': RequestType.GET, 'useCache': true},
  {'url': '/b', 'method': RequestType.POST, 'body': {'x': 1}},
], maxRetries: 2, exponentialBackoff: true);

OneRequest.clearCache();
```

---

## WebSocket (optional)

Nothing connects until you call `socket()`. Each call is a separate connection (different URL allowed). Hard-disable with `configure(enableWebSocket: false)` — then `socket()` throws. Defaults: JSON on, reconnect **off**.

```dart
final socket = OneRequest.socket(
  url: '/ws/chat', // or wss://other.host/path — not tied to HTTP baseUrl
  baseUrl: 'https://realtime.example.com', // optional; else instance / configure
  headers: {'X-Client': 'app'},
  protocols: const ['json'],
  pingInterval: const Duration(seconds: 30), // native only
  connectTimeout: const Duration(seconds: 10),
  autoReconnect: false,
  maxReconnectAttempts: 5,
  reconnectDelay: const Duration(seconds: 2),
  encodeJson: true,
  decodeJson: true,
  onMessage: (event) {},
  onState: (state) {},
  onError: (error, stack) {},
);

await socket.ready;
socket.send({'type': 'hello'}); // Map/List → JSON if encodeJson
socket.send('plain');
socket.messages.listen((event) {});
socket.states.listen((state) {});
debugPrint('${socket.state} ${socket.uri}');
await socket.close(1000, 'bye');
```

Also: `client.openSocket(...)` (uses that instance’s `baseUrl` / `headers`), `OneSocket.connect(...)`, `OneRequest.isWebSocketEnabled()`, `resolveSocketUri`, `resolveRequestUrl`. Extra headers are sent on Android / iOS / desktop; browsers cannot set WebSocket headers.

`SocketState`: `disconnected` / `connecting` / `connected` / `reconnecting` / `closing`.

---

## Connectivity (optional, off by default)

Off until you opt in. Interface up/down (not a full internet ping). Default UI is a snackbar; pick popover, banner, none, or a builder.

```dart
OneRequest.setConnectivity(); // snackbar + “Back online”
OneRequest.setConnectivity(ui: ConnectivityUi.popover);
OneRequest.setConnectivity(ui: ConnectivityUi.banner);
OneRequest.setConnectivity(
  ui: ConnectivityUi.none,
  onChanged: (status) => debugPrint('online=${status.online}'),
);
OneRequest.setConnectivity(
  showOffline: true,
  showOnline: false,
  offlineMessage: 'No internet',
  onlineMessage: 'Back online',
  noticeDuration: const Duration(seconds: 3),
  builder: (context, status, child) {
    if (status.online) return child;
    return Stack(children: [child, const Text('offline')]);
  },
);
OneRequest.setConnectivity(enabled: false);
OneRequest.clearConnectivity();
```

Read without UI: `isConnectivityEnabled()`, `connectivityUi`, `connectivityStatus`, `connectivity` (stream), `checkConnectivity()`.

Host widgets:

```dart
MaterialApp(builder: OneRequest.wrap()); // loading overlay + notices
MaterialApp(
  builder: (context, child) =>
      OneRequest.connectivityOverlay(child: child!),
);
```

`ConnectivityStatus.online` and `.connections` (`NetworkKind`: wifi, mobile, ethernet, vpn, bluetooth, satellite, other, none).

---

## Progress callbacks

`onSendProgress` and `onReceiveProgress` receive `(count, total)` in bytes (`total` is `-1` when unknown). They work on `send`, `request`, and `batch` (map keys `'onSendProgress'` / `'onReceiveProgress'`).

```dart
await api.send<Map<String, dynamic>>(
  url: '/upload',
  method: RequestType.POST,
  formData: true,
  body: {'file': api.fileFromByte(filebyte: bytes)},
  onSendProgress: (sent, total) => debugPrint('upload $sent / $total'),
);

await api.request<List<int>>(
  url: '/report.pdf',
  method: RequestType.GET,
  responsetype: ResponseType.bytes,
  onReceiveProgress: (received, total) => debugPrint('download $received / $total'),
);
```

---

## Cancellation by key

Give a request a `cancelKey`, then cancel it from anywhere. Keys are removed automatically when the request finishes or fails. A user `cancelToken` still works alongside a key.

```dart
// Typeahead: a new search cancels the previous one with the same key.
await api.send<List<dynamic>>(
  url: '/search',
  method: RequestType.GET,
  queryParameters: {'q': query},
  cancelKey: 'search',
  cancelPrevious: true,
);

OneRequest.cancel('search');            // cancel in-flight "search" requests
OneRequest.cancel('search', 'left page');
OneRequest.cancelAll();                 // cancel every keyed request
OneRequest.hasActiveRequest('search');  // bool
OneRequest.activeRequestKeys;           // unmodifiable Set<String>
```

A cancelled request returns `Left('Request was cancelled.')` from `send` or throws `RequestException` from `request`.

---

## Typed response parsing

`parser` turns the response into your model. It runs **after** `innerData` / `unwrap`, so `fromJson` receives the inner payload. If the parser throws, `send` returns `Left` and `request` throws `RequestException` with `code: 'PARSE_ERROR'`.

```dart
class User {
  User(this.id, this.name);
  factory User.fromJson(dynamic json) => User(json['id'] as int, json['name'] as String);
  final int id;
  final String name;
}

final user = await api.request<User>(
  url: '/users/me',
  method: RequestType.GET,
  unwrap: true,
  parser: User.fromJson,
);

final users = await api.send<List<User>>(
  url: '/users',
  method: RequestType.GET,
  parser: (data) => (data as List).map(User.fromJson).toList(),
);
```

---

## Cache: TTL, size cap, strategies

GET responses are cached in memory. Keys include auth / cookie headers, and cached values are returned as copies. `useCache: true` keeps its old behavior (`cacheFirst`).

| `CacheStrategy` | Behavior |
|---|---|
| `networkOnly` | Always network; no cache read/write (default when caching is off) |
| `cacheFirst` | Fresh cached value if present, otherwise network, then cache |
| `networkFirst` | Network; on failure fall back to a cached value |
| `staleWhileRevalidate` | Return cached value right away (even if expired) and refresh in the background; `onCacheRevalidated` gets the fresh result |
| `cacheOnly` | Cache only; `Left` / `RequestException` with `code: 'CACHE_MISS'` if nothing fresh is cached |

```dart
OneRequest.configure(
  defaultCacheTtl: const Duration(minutes: 5),
  maxCacheEntries: 100, // LRU eviction
  defaultCacheStrategy: CacheStrategy.cacheFirst,
);

await api.request<List<User>>(
  url: '/users',
  method: RequestType.GET,
  cacheStrategy: CacheStrategy.staleWhileRevalidate,
  cacheTtl: const Duration(minutes: 1),
  parser: (data) => (data as List).map(User.fromJson).toList(),
  onCacheRevalidated: (fresh) => debugPrint('refreshed ${fresh.length} users'),
);

OneRequest.invalidateCache('/users');                 // one URL (all auth variants)
OneRequest.invalidateCache('/users', queryParameters: {'page': 2});
OneRequest.invalidateCachePrefix('/users');           // every URL starting with it
OneRequest.clearCache();
```

---

## Server-Sent Events (optional)

Nothing connects until you call `sse()`. Works on all six platforms. Hard-disable with `configure(enableSse: false)` — then `sse()` throws. Defaults: JSON decoding on, reconnect **off**.

```dart
final sse = OneRequest.sse(
  url: '/events',                 // or https://other.host/events
  method: RequestType.GET,        // POST with body works for AI / LLM streams
  // body: {'prompt': 'hello'},
  queryParameters: {'topic': 'orders'},
  headers: {'Authorization': 'Bearer …'},
  autoReconnect: true,
  maxReconnectAttempts: 5,
  reconnectDelay: const Duration(seconds: 2),
  decodeJson: true,
  onEvent: (event) => debugPrint('${event.event}: ${event.data}'),
  onState: (state) {},
  onError: (error, stack) {},
);

await sse.ready;
sse.events.listen((event) {
  debugPrint('${event.id} ${event.event} ${event.json ?? event.data}');
});
sse.states.listen((state) {});
await sse.close();
```

- `SseEvent`: `id`, `event` (default `message`), `data`, `json` (decoded or `null`), `retry`.
- `SseState`: `disconnected` / `connecting` / `connected` / `reconnecting` / `closing`.
- On reconnect the last received id is sent as `Last-Event-ID`. A server `retry:` field updates the reconnect delay.
- Also: `client.openSse(...)` (uses that instance's `baseUrl` / `headers`), `OneSse.connect(...)`, `OneRequest.isSseEnabled()`.

---

## Offline request queue (optional, off by default)

When enabled, a request with `queueIfOffline: true` is stored if the device is offline (needs connectivity watching) or fails with a network error. Queued requests replay in FIFO order when connectivity comes back, or when you call `flushOfflineQueue()`.

```dart
OneRequest.setConnectivity(ui: ConnectivityUi.none); // lets the queue see online/offline
OneRequest.setOfflineQueue(
  enabled: true,
  maxQueueSize: 50,
  autoReplay: true,
  saver: (items) async { /* persist items (JSON maps) */ },
  loader: () async => [],                              // restore saved items
  onReplayed: (result) => debugPrint('${result.request.url}: ${result.succeeded}'),
);
await OneRequest.loadOfflineQueue(); // optional: restore from loader

final result = await api.send<Map<String, dynamic>>(
  url: '/orders',
  method: RequestType.POST,
  body: {'sku': 'A1'},
  queueIfOffline: true,
);
// While queued: Left('Device is offline. Request queued for replay.')

OneRequest.offlineQueueStream.listen((OfflineQueueResult r) {});
OneRequest.offlineQueueLength;
OneRequest.offlineQueueItems;          // List<QueuedRequest>
await OneRequest.flushOfflineQueue();  // manual replay
await OneRequest.clearOfflineQueue();
```

Configure equivalents: `enableOfflineQueue`, `offlineQueueMaxSize`, `offlineQueueAutoReplay`. `QueuedRequest` stores `url`, `method`, `body`, `queryParameters`, `header`, and envelope flags (not progress callbacks, parsers, or cancel tokens). A replay that gets a server error is reported as failed and removed; a replay that hits a network error stays queued.

---

## Shorthand verbs and silent mode

```dart
final api = OneRequest(baseUrl: 'https://api.example.com');

final me = await api.get<User>('/users/me', parser: User.fromJson);
await api.post<Map<String, dynamic>>('/posts', body: {'title': 'Hi'});
await api.put<Map<String, dynamic>>('/posts/1', body: {'title': 'Updated'});
await api.patch<Map<String, dynamic>>('/posts/1', body: {'title': 'Patched'});
await api.delete<dynamic>('/posts/1');
```

Shorthands call `request<T>()`: they return `T` or throw `RequestException`, and take the same options (`parser`, `unwrap`, `loader`, `timeout`, `cancelKey`, cache options, progress callbacks, `queueIfOffline`, …). `body` accepts a `Map`, `List`, `String`, or `FormData`; `send` / `request` accept those too.

```dart
OneRequest.configure(silent: true); // no loader, error, or success overlays
OneRequest.configure(silent: true, enableErrorOverlay: true); // keep error overlay
```

---

## In-flight GET deduplication (opt-in)

When enabled, identical GETs that are already running share one network call. The key includes the resolved URL, sorted query, auth / cookie headers, response type, and `innerData` / `unwrap`, so different users never share a response. Each caller still gets its own copy (or its own `parser` result). Requests with `cancelToken`, `cancelKey`, custom `interceptors`, or progress callbacks are never shared.

```dart
OneRequest.configure(defaultDeduplicateInFlight: true); // off by default

// or per call:
await api.get<List<dynamic>>('/feed', deduplicateInFlight: true);
```

---

## Logging

Off by default.

```dart
OneRequest.configure(
  enableErrorLogger: true,
  enableResponseLogger: true,
);
OneRequest.logger; // logging package Logger
```

---

## Re-exported types

From `package:one_request/one_request.dart` you already have `CancelToken`, `Interceptor`, `FormData`, `MultipartFile`, `DioException`, `Either` / `Left` / `Right`, `EasyLoading` / `EasyLoadingMaskType`, plus this package’s `RequestType`, `ResponseType`, `ContentType`, `RequestException`, `OneSocket`, `ConnectivityUi`, `resolveSocketUri`, `resolveRequestUrl`, `CacheStrategy`, `OneSse`, `SseEvent`, `SseState`, `OfflineQueue`, `QueuedRequest`, `OfflineQueueResult`. Add only `one_request` — do not add extra HTTP, socket, or connectivity packages.

---

## Platforms

Declared in `pubspec.yaml`: Android, iOS, web, Windows, macOS, Linux. HTTP, WebSocket, SSE, and the offline queue run on all of them. Path uploads (`file` / `fileFromPath`) are native-only. Compatibility gates: `tool/check_compatibility.ps1` (analyze + VM tests + Chrome).

---

## Migrating from 2.x

| 2.x | 3.x |
|---|---|
| `Either<T, String>` | `Either<String, T>` |
| `Left` = success | `Right` = success |
| `fold((data) {}, (error) {})` | `fold(ifRight: ..., ifLeft: ...)` |
| `.left` / `.right` | `getOrNull()` / `leftOrNull()` |

Or stop folding and use `request<T>()`.

---

## Example

See [`example/lib/main.dart`](example/lib/main.dart) — HTTP, WebSocket, connectivity UI toggles, progress, keyed cancel, typed parser, cache strategies, SSE, and the offline queue.

## License

GPL-3.0
