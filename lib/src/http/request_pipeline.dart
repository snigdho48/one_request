part of '../dio_request.dart';

mixin _OneRequestPipeline {
  // ---------------------------------------------------------------------------
  // Internal HTTP pipeline
  // ---------------------------------------------------------------------------

  String _finalizeError(String message, {int? statusCode}) =>
      finalizeErrorMessage(
        message,
        sanitizeErrorMessages: OneRequest._config.sanitizeErrorMessages,
        maxErrorMessageLength: OneRequest._config.maxErrorMessageLength,
        showStatusCodeInError: OneRequest._config.showStatusCodeInError,
        statusCode: statusCode,
      );

  _HttpOutcome<T> _transformData<T>(
    dynamic rawData, {
    required bool unwrap,
    required T Function(dynamic data)? parser,
    required String url,
    int? statusCode,
  }) {
    try {
      dynamic processed = rawData;
      if (unwrap) {
        processed = unwrapPayload(processed);
      }
      if (parser != null) {
        return _HttpOutcome.success(parser(processed));
      }
      return _HttpOutcome.success(processed as T);
    } catch (e, stack) {
      final msg = _finalizeError(
        'Failed to parse response: $e',
        statusCode: statusCode,
      );
      RequestLogger.logError(
        enabled: OneRequest._config.errorLoggerEnabled,
        error: msg,
        url: url,
        statusCode: statusCode,
      );
      OneRequest._config.customLogger?.call(e, stack);
      return _failure<T>(
        msg,
        url: url,
        statusCode: statusCode,
        code: 'PARSE_ERROR',
      );
    }
  }

  Future<_HttpOutcome<T>> _httpequest<T extends Object?>({
    dynamic body,
    Map<String, dynamic>? queryParameters,
    bool formData = false,
    ResponseType responsetype = ResponseType.json,
    required String url,
    required RequestType method,
    Map<String, String>? header,
    int? maxRedirects,
    ContentType contentType = ContentType.json,
    int? timeout,
    dio.Options? options,
    bool innderData = false,
    bool unwrap = false,
    bool loader = true,
    bool resultOverlay = true,
    dio.CancelToken? cancelToken,
    String? cancelKey,
    bool cancelPrevious = false,
    List<dio.Interceptor>? interceptors,
    int? maxRetries,
    Duration? retryDelay,
    bool? useCache,
    CacheStrategy? cacheStrategy,
    Duration? cacheTtl,
    void Function(T data)? onCacheRevalidated,
    dio.ProgressCallback? onSendProgress,
    dio.ProgressCallback? onReceiveProgress,
    T Function(dynamic data)? parser,
    bool queueIfOffline = false,
    bool? deduplicateInFlight,
  }) async {
    final int effectiveTimeout =
        timeout ?? OneRequest._config.defaultTimeoutSeconds;
    final int effectiveMaxRetries =
        maxRetries ?? OneRequest._config.defaultMaxRetries;
    final Duration effectiveRetryDelay =
        retryDelay ?? OneRequest._config.defaultRetryDelay;
    final int effectiveMaxRedirects =
        maxRedirects ?? OneRequest._config.defaultMaxRedirects;
    final bool effectiveUseCache =
        useCache ?? OneRequest._config.defaultUseCache;
    final Duration? effectiveCacheTtl =
        cacheTtl ?? OneRequest._config.defaultCacheTtl;

    final bool isGet = method == RequestType.GET;
    final CacheStrategy effectiveCacheStrategy = isGet
        ? (cacheStrategy ??
            (effectiveUseCache
                ? OneRequest._config.defaultCacheStrategy
                : CacheStrategy.networkOnly))
        : CacheStrategy.networkOnly;

    url =
        resolveRequestUrl(url, baseUrl: (this as OneRequest)._effectiveBaseUrl);

    // Merge: configure headers -> instance headers -> per-request (last wins)
    Map<String, String> finalHeaders = {
      ...(this as OneRequest)._effectiveHeaders,
      if (header != null) ...header,
    };

    if (finalHeaders.isEmpty) {
      finalHeaders = {
        if (!formData) 'Content-Type': 'application/json',
        'Accept': 'application/json',
      };
    } else {
      if (!formData) {
        finalHeaders.putIfAbsent('Content-Type', () => 'application/json');
      }
      finalHeaders.putIfAbsent('Accept', () => 'application/json');
    }

    RequestLogger.logRequest(
      enabled: OneRequest._config.loggerEnabled,
      authHeaderName: OneRequest._config.authHeaderName,
      method: method.value,
      url: url,
      headers: finalHeaders,
      queryParameters: queryParameters,
      body: body is Map ? Map<String, dynamic>.from(body) : null,
      formData: formData,
    );

    // Cache key resolution for GET requests
    String? cacheKey;
    if (isGet && effectiveCacheStrategy != CacheStrategy.networkOnly) {
      final cacheHeaders = Map<String, String>.from(finalHeaders);
      if (OneRequest._authInterceptor != null &&
          headerValue(cacheHeaders, OneRequest._config.authHeaderName) ==
              null) {
        final token = await OneRequest._authInterceptor!.getAccessToken();
        if (token != null && token.isNotEmpty) {
          cacheHeaders[OneRequest._config.authHeaderName] =
              '${OneRequest._authInterceptor!.headerPrefix}$token';
        }
      }
      cacheKey = OneRequest._cache.buildKey(
        url,
        queryParameters,
        cacheHeaders,
        authHeaderName: OneRequest._config.authHeaderName,
      );
    }

    // Pre-network cache strategies
    if (isGet && cacheKey != null) {
      if (effectiveCacheStrategy == CacheStrategy.cacheFirst) {
        final hit = OneRequest._cache
            .get(cacheKey, allowStale: false, clone: parser == null);
        if (hit != null) {
          return _transformData<T>(
            hit.value,
            unwrap: unwrap,
            parser: parser,
            url: url,
          );
        }
      } else if (effectiveCacheStrategy == CacheStrategy.cacheOnly) {
        final hit = OneRequest._cache
            .get(cacheKey, allowStale: false, clone: parser == null);
        if (hit != null) {
          return _transformData<T>(
            hit.value,
            unwrap: unwrap,
            parser: parser,
            url: url,
          );
        }
        final msg = _finalizeError('No cached response available for $url');
        return _failure<T>(msg, url: url, code: 'CACHE_MISS');
      } else if (effectiveCacheStrategy == CacheStrategy.staleWhileRevalidate) {
        final hit = OneRequest._cache
            .get(cacheKey, allowStale: true, clone: parser == null);
        if (hit != null) {
          final transformed = _transformData<T>(
            hit.value,
            unwrap: unwrap,
            parser: parser,
            url: url,
          );
          unawaited(
            _executeNetwork<T>(
              url: url,
              method: method,
              body: body,
              queryParameters: queryParameters,
              formData: formData,
              responsetype: responsetype,
              finalHeaders: finalHeaders,
              effectiveMaxRedirects: effectiveMaxRedirects,
              contentType: contentType,
              effectiveTimeout: effectiveTimeout,
              options: options,
              innderData: innderData,
              unwrap: unwrap,
              loader: false,
              resultOverlay: false,
              cancelToken: cancelToken,
              cancelKey: null,
              cancelPrevious: false,
              interceptors: interceptors,
              effectiveMaxRetries: effectiveMaxRetries,
              effectiveRetryDelay: effectiveRetryDelay,
              cacheKey: cacheKey,
              writeToCache: true,
              effectiveCacheTtl: effectiveCacheTtl,
              onSendProgress: onSendProgress,
              onReceiveProgress: onReceiveProgress,
              parser: parser,
            ).then((fresh) {
              if (!fresh.isFailure && onCacheRevalidated != null) {
                onCacheRevalidated(fresh.data as T);
              }
            }),
          );
          return transformed;
        }
      }
    }

    // Offline queue short-circuit when connectivity is known offline
    final bool canQueueOffline =
        queueIfOffline && OfflineQueue.instance.isEnabled;
    if (canQueueOffline &&
        ConnectivityWatch.isEnabled &&
        !ConnectivityWatch.instance.status.online) {
      await _enqueueOffline(
        url: url,
        method: method,
        body: body,
        queryParameters: queryParameters,
        header: header,
        contentType: contentType,
        responseType: responsetype,
        innerData: innderData,
      );
      const msg = 'Device is offline. Request queued for replay.';
      return _failure<T>(
        msg,
        url: url,
        code: 'QUEUED_OFFLINE',
        isNetworkFailure: true,
      );
    }

    final bool shouldWriteCache = isGet &&
        cacheKey != null &&
        effectiveCacheStrategy != CacheStrategy.networkOnly &&
        effectiveCacheStrategy != CacheStrategy.cacheOnly;

    Future<_HttpOutcome<T>> runNetwork({required bool deferTransform}) async {
      final outcome = await _executeNetwork<T>(
        url: url,
        method: method,
        body: body,
        queryParameters: queryParameters,
        formData: formData,
        responsetype: responsetype,
        finalHeaders: finalHeaders,
        effectiveMaxRedirects: effectiveMaxRedirects,
        contentType: contentType,
        effectiveTimeout: effectiveTimeout,
        options: options,
        innderData: innderData,
        unwrap: unwrap,
        loader: loader,
        resultOverlay: resultOverlay,
        cancelToken: cancelToken,
        cancelKey: cancelKey,
        cancelPrevious: cancelPrevious,
        interceptors: interceptors,
        effectiveMaxRetries: effectiveMaxRetries,
        effectiveRetryDelay: effectiveRetryDelay,
        cacheKey: cacheKey,
        writeToCache: shouldWriteCache,
        effectiveCacheTtl: effectiveCacheTtl,
        onSendProgress: onSendProgress,
        onReceiveProgress: onReceiveProgress,
        parser: parser,
        deferTransform: deferTransform,
      );

      // networkFirst fallback on failure
      if (outcome.isFailure &&
          isGet &&
          cacheKey != null &&
          effectiveCacheStrategy == CacheStrategy.networkFirst) {
        final fallbackHit = OneRequest._cache.get(
          cacheKey,
          allowStale: true,
          clone: deferTransform ? false : parser == null,
        );
        if (fallbackHit != null) {
          if (deferTransform) {
            return _HttpOutcome<T>.success(fallbackHit.value as T?);
          }
          return _transformData<T>(
            fallbackHit.value,
            unwrap: unwrap,
            parser: parser,
            url: url,
          );
        }
      }

      // Enqueue on network failure when queueIfOffline is opted in
      if (outcome.isFailure && outcome.isNetworkFailure && canQueueOffline) {
        await _enqueueOffline(
          url: url,
          method: method,
          body: body,
          queryParameters: queryParameters,
          header: header,
          contentType: contentType,
          responseType: responsetype,
          innerData: innderData,
        );
      }

      return outcome;
    }

    final bool wantsDedup =
        deduplicateInFlight ?? OneRequest._config.defaultDeduplicateInFlight;
    final bool canDedup = wantsDedup &&
        isGet &&
        (interceptors == null || interceptors.isEmpty) &&
        cancelToken == null &&
        cancelKey == null &&
        onSendProgress == null &&
        onReceiveProgress == null;

    if (!canDedup) {
      return runNetwork(deferTransform: false);
    }

    final dedupHeaders = Map<String, String>.from(finalHeaders);
    if (OneRequest._authInterceptor != null &&
        headerValue(dedupHeaders, OneRequest._config.authHeaderName) == null) {
      final token = await OneRequest._authInterceptor!.getAccessToken();
      if (token != null && token.isNotEmpty) {
        dedupHeaders[OneRequest._config.authHeaderName] =
            '\${OneRequest._authInterceptor!.headerPrefix}$token';
      }
    }
    final dedupKey = [
      OneRequest._cache.buildKey(
        url,
        queryParameters,
        dedupHeaders,
        authHeaderName: OneRequest._config.authHeaderName,
      ),
      'rt=\${responsetype.name}',
      'inner=$innderData',
      'unwrap=$unwrap',
      'cs=\${effectiveCacheStrategy.name}',
      'timeout=$effectiveTimeout',
      'retries=$effectiveMaxRetries',
      'redirects=$effectiveMaxRedirects',
    ].join('|');

    final join = await OneRequest._inFlight.join(dedupKey, () async {
      final raw = await runNetwork(deferTransform: true);
      if (raw.isFailure) {
        return SharedHttpResult.failure(
          error: raw.error,
          exception: raw.exception,
          statusCode: raw.statusCode,
          url: raw.url,
          isNetworkFailure: raw.isNetworkFailure,
        );
      }
      return SharedHttpResult.success(raw.data);
    });

    final shared = join.result;
    if (shared.isFailure) {
      return _HttpOutcome<T>.failure(
        error: shared.error,
        exception: shared.exception,
        statusCode: shared.statusCode,
        url: shared.url,
        isNetworkFailure: shared.isNetworkFailure,
      );
    }
    final dynamic value = (parser == null && join.joined)
        ? RequestCache.cloneValue(shared.data)
        : shared.data;
    final transformed = _transformData<T>(
      value,
      unwrap: unwrap,
      parser: parser,
      url: url,
    );
    if (transformed.isFailure &&
        resultOverlay &&
        OneRequest._config.globalErrorOverlayEnabled) {
      LoadingStuff.showError(transformed.error!);
    }
    return transformed;
  }

  Future<void> _enqueueOffline({
    required String url,
    required RequestType method,
    dynamic body,
    Map<String, dynamic>? queryParameters,
    Map<String, String>? header,
    required ContentType contentType,
    required ResponseType responseType,
    required bool innerData,
  }) async {
    await OfflineQueue.instance.enqueue(
      QueuedRequest(
        id: OfflineQueue.instance.nextId(),
        url: url,
        method: method,
        body: body,
        queryParameters: queryParameters,
        header: header,
        contentType: contentType,
        responseType: responseType,
        innerData: innerData,
      ),
    );
  }

  Future<_HttpOutcome<T>> _executeNetwork<T extends Object?>({
    required String url,
    required RequestType method,
    dynamic body,
    Map<String, dynamic>? queryParameters,
    required bool formData,
    required ResponseType responsetype,
    required Map<String, String> finalHeaders,
    required int effectiveMaxRedirects,
    required ContentType contentType,
    required int effectiveTimeout,
    dio.Options? options,
    required bool innderData,
    required bool unwrap,
    required bool loader,
    required bool resultOverlay,
    dio.CancelToken? cancelToken,
    String? cancelKey,
    required bool cancelPrevious,
    List<dio.Interceptor>? interceptors,
    required int effectiveMaxRetries,
    required Duration effectiveRetryDelay,
    required String? cacheKey,
    required bool writeToCache,
    required Duration? effectiveCacheTtl,
    dio.ProgressCallback? onSendProgress,
    dio.ProgressCallback? onReceiveProgress,
    T Function(dynamic data)? parser,
    bool deferTransform = false,
  }) async {
    final startTime = DateTime.now();
    final r = _dioForCall(interceptors);

    // Keyed & user cancellation wiring
    final requestCancelToken = dio.CancelToken();
    if (cancelKey != null) {
      OneRequest._cancellation.register(
        cancelKey,
        requestCancelToken,
        cancelPrevious: cancelPrevious,
      );
    }
    if (cancelToken != null) {
      if (cancelToken.isCancelled) {
        requestCancelToken.cancel(cancelToken.cancelError?.message);
      } else {
        cancelToken.whenCancel.then((_) {
          if (!requestCancelToken.isCancelled) {
            requestCancelToken.cancel(cancelToken.cancelError?.message);
          }
        });
      }
    }

    final shouldShowLoader = loader && OneRequest._config.globalLoaderEnabled;
    final shouldShowOverlay = resultOverlay &&
        (OneRequest._config.globalErrorOverlayEnabled ||
            OneRequest._config.globalSuccessOverlayEnabled);
    if (shouldShowLoader || shouldShowOverlay) {
      OneRequest._ensureLoadingConfig();
    }
    if (shouldShowLoader) {
      LoadingStuff.loading();
    }

    int attempt = 0;
    int redirectsFollowed = 0;
    final timeoutDuration = Duration(seconds: effectiveTimeout);

    try {
      while (true) {
        final timeoutToken = dio.CancelToken();
        if (requestCancelToken.isCancelled) {
          timeoutToken.cancel(requestCancelToken.cancelError?.message);
        } else {
          requestCancelToken.whenCancel.then((_) {
            if (!timeoutToken.isCancelled) {
              timeoutToken.cancel(requestCancelToken.cancelError?.message);
            }
          });
        }

        try {
          final dio.Response response = await r
              .request(
            url,
            data: formData && body is Map
                ? dio.FormData.fromMap(Map<String, dynamic>.from(body))
                : body,
            queryParameters: queryParameters,
            onSendProgress: onSendProgress,
            onReceiveProgress: onReceiveProgress,
            options: options ??
                dio.Options(
                  contentType: formData ? null : contentType.value,
                  responseType: responsetype.value,
                  followRedirects: effectiveMaxRedirects > 0,
                  method: method.value,
                  headers: finalHeaders,
                  maxRedirects:
                      effectiveMaxRedirects > 0 ? effectiveMaxRedirects : 0,
                  sendTimeout: timeoutDuration,
                  receiveTimeout: timeoutDuration,
                  connectTimeout: kIsWeb ? null : timeoutDuration,
                  validateStatus: (status) => true,
                ),
            cancelToken: timeoutToken,
          )
              .timeout(
            timeoutDuration,
            onTimeout: () {
              if (!timeoutToken.isCancelled) {
                timeoutToken.cancel('Request timeout');
              }
              RequestLogger.logError(
                enabled: OneRequest._config.errorLoggerEnabled,
                error: 'Request timeout after ${effectiveTimeout}s',
                url: url,
                statusCode: null,
              );
              throw ApiNotRespondingException('Request timeout', url);
            },
          );

          final duration = DateTime.now().difference(startTime);

          if (shouldShowLoader) {
            EasyLoading.dismiss();
          }

          if ([200, 201, 202, 203, 204].contains(response.statusCode)) {
            final dynamic responseJson = response.data;

            RequestLogger.logResponse(
              enabled: OneRequest._config.responseLoggerEnabled,
              statusCode: response.statusCode,
              statusMessage: response.statusMessage,
              data: responseJson,
              url: url,
              duration: duration,
            );

            if (innderData) {
              try {
                if (responseJson is Map &&
                    responseJson['data'] != null &&
                    responseJson['data'] != '') {
                  final inner = responseJson['data'];
                  final parsed = deferTransform
                      ? _HttpOutcome<T>.success(inner as T?)
                      : _transformData<T>(
                          inner,
                          unwrap: unwrap,
                          parser: parser,
                          url: url,
                          statusCode: response.statusCode,
                        );
                  if (!parsed.isFailure && writeToCache && cacheKey != null) {
                    OneRequest._cache
                        .put(cacheKey, inner, ttl: effectiveCacheTtl);
                  }
                  if (parsed.isFailure &&
                      resultOverlay &&
                      OneRequest._config.globalErrorOverlayEnabled) {
                    LoadingStuff.showError(parsed.error!);
                  }
                  return parsed;
                } else {
                  if (resultOverlay &&
                      OneRequest._config.globalSuccessOverlayEnabled &&
                      responseJson is Map &&
                      responseJson['message'] != null) {
                    EasyLoading.showSuccess(responseJson['message'].toString());
                  }
                  return _failure<T>(
                    responseJson.toString(),
                    url: url,
                    statusCode: response.statusCode,
                    body: responseJson,
                  );
                }
              } catch (e) {
                final msg =
                    CustomExceptionHandlers(error: e).getExceptionString();
                RequestLogger.logError(
                  enabled: OneRequest._config.errorLoggerEnabled,
                  error: msg,
                  url: url,
                  statusCode: response.statusCode,
                );
                if (resultOverlay &&
                    OneRequest._config.globalErrorOverlayEnabled) {
                  LoadingStuff.showError(msg);
                }
                return _failure<T>(
                  msg,
                  url: url,
                  statusCode: response.statusCode,
                );
              }
            }

            final parsed = deferTransform
                ? _HttpOutcome<T>.success(responseJson as T?)
                : _transformData<T>(
                    responseJson,
                    unwrap: unwrap,
                    parser: parser,
                    url: url,
                    statusCode: response.statusCode,
                  );
            if (parsed.isFailure) {
              if (resultOverlay &&
                  OneRequest._config.globalErrorOverlayEnabled) {
                LoadingStuff.showError(parsed.error!);
              }
              return parsed;
            }
            if (resultOverlay &&
                OneRequest._config.globalSuccessOverlayEnabled) {
              EasyLoading.showSuccess(
                response.statusMessage?.toString() ?? 'Success',
              );
            }
            if (writeToCache && cacheKey != null) {
              OneRequest._cache
                  .put(cacheKey, responseJson, ttl: effectiveCacheTtl);
            }
            return parsed;
          } else {
            String errorMsg;

            if (response.statusCode != null &&
                response.statusCode! >= 300 &&
                response.statusCode! < 400) {
              RequestLogger.logResponse(
                enabled: OneRequest._config.responseLoggerEnabled,
                statusCode: response.statusCode,
                statusMessage: response.statusMessage,
                data: response.data,
                url: url,
                duration: duration,
              );

              final String? location = response.headers.value('location') ??
                  response.headers.value('Location');
              if (location != null) {
                RequestLogger.logInfo(
                  enabled: OneRequest._config.responseLoggerEnabled,
                  message: 'Redirect detected: $url → $location',
                  url: url,
                );
                if (effectiveMaxRedirects > 0 &&
                    redirectsFollowed < effectiveMaxRedirects) {
                  RequestLogger.logInfo(
                    enabled: OneRequest._config.responseLoggerEnabled,
                    message: 'Following redirect to: $location',
                    url: location,
                  );
                  url = Uri.parse(url).resolve(location).toString();
                  redirectsFollowed++;
                  continue;
                } else {
                  errorMsg =
                      'Redirect not followed. Please check URL: $url (Status: ${response.statusCode})';
                }
              } else {
                errorMsg =
                    'Redirect ${response.statusCode} but no location header found';
              }
            } else if (OneRequest._config.customErrorHandler != null &&
                asStringKeyedMap(response.data) != null) {
              final customMsg = OneRequest._config.customErrorHandler!(
                asStringKeyedMap(response.data)!,
                response.statusCode,
                url,
              );
              errorMsg = customMsg.trim().isNotEmpty
                  ? customMsg.trim()
                  : 'Request failed with status ${response.statusCode}';
            } else {
              final extractedMsg = _extractErrorMessage(response.data);
              if (extractedMsg != null && extractedMsg.trim().isNotEmpty) {
                errorMsg = extractedMsg.trim();
              } else if (response.statusMessage != null &&
                  response.statusMessage!.trim().isNotEmpty) {
                errorMsg = response.statusMessage!.trim();
              } else {
                if (response.statusCode == 401) {
                  errorMsg = 'Unauthorized. Please login again.';
                } else if (response.statusCode == 403) {
                  errorMsg = 'Access forbidden. You do not have permission.';
                } else if (response.statusCode == 404) {
                  errorMsg = 'Resource not found.';
                } else if (response.statusCode == 500) {
                  errorMsg = 'Server error. Please try again later.';
                } else {
                  errorMsg =
                      'Request failed with status ${response.statusCode}';
                }
              }
            }

            errorMsg =
                _finalizeError(errorMsg, statusCode: response.statusCode);

            RequestLogger.logError(
              enabled: OneRequest._config.errorLoggerEnabled,
              error: errorMsg,
              url: url,
              statusCode: response.statusCode,
            );

            if (resultOverlay && OneRequest._config.globalErrorOverlayEnabled) {
              LoadingStuff.showError(errorMsg);
            }
            return _failure<T>(
              errorMsg,
              url: url,
              statusCode: response.statusCode,
              body: response.data,
            );
          }
        } on dio.DioException catch (e) {
          if (shouldShowLoader) EasyLoading.dismiss();
          String msg;
          bool shouldRetry = false;
          bool isNetFailure = false;

          if (e.type == dio.DioExceptionType.connectionTimeout ||
              e.type == dio.DioExceptionType.sendTimeout ||
              e.type == dio.DioExceptionType.receiveTimeout) {
            if (!timeoutToken.isCancelled) {
              timeoutToken.cancel('Request timeout');
            }
            msg = CustomExceptionHandlers(
              error: ApiNotRespondingException('Request timeout', url),
            ).getExceptionString();
            shouldRetry = attempt < effectiveMaxRetries;
            msg = _finalizeError(msg);
            RequestLogger.logError(
              enabled: OneRequest._config.errorLoggerEnabled,
              error: msg,
              url: url,
              statusCode: null,
            );
          } else if (e.type == dio.DioExceptionType.connectionError) {
            isNetFailure = true;
            msg = CustomExceptionHandlers(
              error: FetchDataException(e.message ?? 'Network error', url),
            ).getExceptionString();
            if (msg.isEmpty) {
              msg =
                  'Unable to connect to server. Please check your connection.';
            }
            shouldRetry = attempt < effectiveMaxRetries;
            msg = _finalizeError(msg);
            RequestLogger.logError(
              enabled: OneRequest._config.errorLoggerEnabled,
              error: msg,
              url: url,
              statusCode: null,
            );
          } else if (e.type == dio.DioExceptionType.badResponse) {
            if (OneRequest._config.customErrorHandler != null &&
                asStringKeyedMap(e.response?.data) != null) {
              final customMsg = OneRequest._config.customErrorHandler!(
                asStringKeyedMap(e.response?.data)!,
                e.response?.statusCode,
                url,
              );
              msg = customMsg.trim().isNotEmpty
                  ? customMsg.trim()
                  : 'Request failed (Status: ${e.response?.statusCode ?? 'unknown'})';
            } else {
              final extractedMsg = _extractErrorMessage(e.response?.data);
              if (extractedMsg != null && extractedMsg.trim().isNotEmpty) {
                msg = extractedMsg.trim();
              } else {
                final defaultMsg = (e.message?.trim().isNotEmpty == true)
                    ? e.message!.trim()
                    : 'Bad request';
                msg = CustomExceptionHandlers(
                  error: BadRequestException(defaultMsg, url),
                ).getExceptionString();
              }
            }
            if (msg.trim().isEmpty) {
              msg =
                  'Request failed (Status: ${e.response?.statusCode ?? 'unknown'})';
            }
            msg = _finalizeError(msg, statusCode: e.response?.statusCode);
            RequestLogger.logError(
              enabled: OneRequest._config.errorLoggerEnabled,
              error: msg,
              url: url,
              statusCode: e.response?.statusCode,
            );
          } else if (e.type == dio.DioExceptionType.cancel) {
            final userCancelled = requestCancelToken.isCancelled;
            final timeoutCancel = !userCancelled &&
                (timeoutToken.cancelError?.message == 'Request timeout' ||
                    (e.message?.toLowerCase().contains('timeout') ?? false));
            if (timeoutCancel) {
              msg = 'Request timeout';
              shouldRetry = attempt < effectiveMaxRetries;
            } else {
              msg = 'Request was cancelled.';
            }
            msg = _finalizeError(msg);
            RequestLogger.logError(
              enabled: OneRequest._config.errorLoggerEnabled,
              error: msg,
              url: url,
              statusCode: null,
            );
          } else {
            msg = CustomExceptionHandlers(
              error: FetchDataException(e.message ?? 'Network error', url),
            ).getExceptionString();
            if (msg.isEmpty) {
              msg =
                  'Unable to connect to server. Please check your connection.';
            }
            msg = _finalizeError(msg);
            RequestLogger.logError(
              enabled: OneRequest._config.errorLoggerEnabled,
              error: msg,
              url: url,
              statusCode: null,
            );
          }

          OneRequest._config.customLogger?.call(e, e.stackTrace);

          if (shouldRetry && !requestCancelToken.isCancelled) {
            attempt++;
            RequestLogger.logWarning(
              enabled: OneRequest._config.errorLoggerEnabled,
              message:
                  'Retrying request (attempt $attempt/$effectiveMaxRetries)...',
              url: url,
            );
            await Future.delayed(effectiveRetryDelay);
            continue;
          }
          if (resultOverlay && OneRequest._config.globalErrorOverlayEnabled) {
            LoadingStuff.showError(msg);
          }
          return _failure<T>(
            msg,
            url: url,
            statusCode: e.response?.statusCode,
            body: e.response?.data,
            isNetworkFailure: isNetFailure,
          );
        } on SocketException catch (e) {
          if (shouldShowLoader) EasyLoading.dismiss();
          var msg = CustomExceptionHandlers(error: e).getExceptionString();
          if (msg.isEmpty) {
            msg =
                'Network error: Unable to connect to server. Please check your internet connection.';
          }
          msg = _finalizeError(msg);
          RequestLogger.logError(
            enabled: OneRequest._config.errorLoggerEnabled,
            error: msg,
            url: url,
            statusCode: null,
          );
          OneRequest._config.customLogger?.call(e, null);
          if (attempt < effectiveMaxRetries &&
              !requestCancelToken.isCancelled) {
            attempt++;
            RequestLogger.logWarning(
              enabled: OneRequest._config.errorLoggerEnabled,
              message:
                  'Retrying request (attempt $attempt/$effectiveMaxRetries)...',
              url: url,
            );
            await Future.delayed(effectiveRetryDelay);
            continue;
          }
          if (resultOverlay && OneRequest._config.globalErrorOverlayEnabled) {
            LoadingStuff.showError(msg);
          }
          return _failure<T>(msg, url: url, isNetworkFailure: true);
        } on AppException catch (e) {
          if (shouldShowLoader) EasyLoading.dismiss();
          var msg = CustomExceptionHandlers(error: e).getExceptionString();
          if (msg.isEmpty) {
            msg = 'An error occurred while processing your request.';
          }
          msg = _finalizeError(msg);
          RequestLogger.logError(
            enabled: OneRequest._config.errorLoggerEnabled,
            error: msg,
            url: url,
            statusCode: null,
          );
          OneRequest._config.customLogger?.call(e, null);
          final timedOut = e is ApiNotRespondingException;
          if (timedOut &&
              attempt < effectiveMaxRetries &&
              !requestCancelToken.isCancelled) {
            attempt++;
            RequestLogger.logWarning(
              enabled: OneRequest._config.errorLoggerEnabled,
              message:
                  'Retrying request (attempt $attempt/$effectiveMaxRetries)...',
              url: url,
            );
            await Future.delayed(effectiveRetryDelay);
            continue;
          }
          if (resultOverlay && OneRequest._config.globalErrorOverlayEnabled) {
            LoadingStuff.showError(msg);
          }
          return _failure<T>(msg, url: url);
        } catch (e, stack) {
          if (shouldShowLoader) EasyLoading.dismiss();
          var msg = CustomExceptionHandlers(error: e).getExceptionString();
          if (msg.isEmpty) {
            msg = 'An unexpected error occurred: ${e.toString()}';
          }
          msg = _finalizeError(msg);
          RequestLogger.logError(
            enabled: OneRequest._config.errorLoggerEnabled,
            error: msg,
            url: url,
            statusCode: null,
          );
          OneRequest._config.customLogger?.call(e, stack);
          if (resultOverlay && OneRequest._config.globalErrorOverlayEnabled) {
            LoadingStuff.showError(msg);
          }
          return _failure<T>(msg, url: url);
        }
      }
    } finally {
      if (cancelKey != null) {
        OneRequest._cancellation.unregister(cancelKey, requestCancelToken);
      }
    }
  }

  String? _extractErrorMessage(dynamic data) => RestErrorParser.fromData(data);

  dio.Dio _dioForCall(List<dio.Interceptor>? extra) {
    if (extra == null || extra.isEmpty) return OneRequest._dio;
    final clone = dio.Dio(
      dio.BaseOptions(
        connectTimeout: OneRequest._dio.options.connectTimeout,
        sendTimeout: OneRequest._dio.options.sendTimeout,
        receiveTimeout: OneRequest._dio.options.receiveTimeout,
      ),
    );
    clone.httpClientAdapter = OneRequest._dio.httpClientAdapter;
    clone.interceptors.addAll(OneRequest._dio.interceptors);
    clone.interceptors.addAll(extra);
    return clone;
  }

  _HttpOutcome<T> _failure<T>(
    String message, {
    String? url,
    int? statusCode,
    dynamic body,
    String? code,
    bool isNetworkFailure = false,
  }) {
    return _HttpOutcome.failure(
      error: message,
      url: url,
      statusCode: statusCode,
      isNetworkFailure: isNetworkFailure,
      exception: exceptionFromFailure(
        message,
        url: url,
        statusCode: statusCode,
        body: body,
        code: code,
      ),
    );
  }
}
