/// 用户自定义提取（UGE）注入脚本。
///
/// - [kUgeCaptureJs]：在 document-start 注入，捕获 fetch/XHR/媒体元素/
///   performance/页面脚本里的媒体、字幕、图片地址，并通过 Flutter handler
///   发送给 Dart 侧做进一步探测。
/// - [kUgeCompatibilityJs]：可选的浏览器兼容层，仅补齐 WKWebView 缺失的
///   Safari 常见 API，不覆盖原生实现。
library;

const String kUgeCaptureJs = r'''
(function() {
  if (window.__downloUgeCaptureInstalled) return;
  window.__downloUgeCaptureInstalled = true;

  var seenMedia = new Set();
  var seenAsset = new Set();
  var seenImageCandidate = new Set();
  var seenPerf = new Set();
  var seenScriptText = new Set();
  var pendingTextScans = 0;
  var candidateCount = 0;
  var MAX_CANDIDATES = 60;
  var MAX_TEXT_SCAN = 1024 * 1024;
  var MAX_TEXT_BYTES = 2 * 1024 * 1024;

  function absolute(raw) {
    try { return new URL(raw, location.href).href; } catch (e) { return raw; }
  }
  function cleanUrl(raw) {
    if (!raw || typeof raw !== 'string') return '';
    var v = raw.trim();
    if (!v) return '';
    try { v = v.replace(/\\\//g, '/'); } catch (e) {}
    try { v = v.replace(/&amp;/g, '&'); } catch (e) {}
    if (v.indexOf('//') === 0) {
      v = (location.protocol || 'https:') + v;
    } else if (v.charAt(0) === '/' && v.charAt(1) !== '/') {
      v = absolute(v);
    } else if (!/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(v)) {
      v = absolute(v);
    }
    return v;
  }
  function isIgnoredUrl(url) {
    if (!url || typeof url !== 'string') return true;
    var lower = url.toLowerCase();
    if (lower.indexOf('javascript:') === 0 ||
        lower.indexOf('blob:') === 0 ||
        lower.indexOf('data:') === 0 ||
        lower.indexOf('about:') === 0 ||
        lower.indexOf('chrome-extension:') === 0 ||
        lower.indexOf('devtools:') === 0) return true;
    if (lower.indexOf('/__ladder/') >= 0) return true;
    return false;
  }
  function extOf(lowerPath) {
    var base = lowerPath.substring(lowerPath.lastIndexOf('/') + 1);
    var dot = base.lastIndexOf('.');
    if (dot <= 0 || dot >= base.length - 1) return '';
    return base.substring(dot + 1);
  }
  var DIRECT_EXTS = { mp4:1, m4v:1, flv:1, webm:1, mkv:1, mov:1, avi:1, '3gp':1 };
  var AUDIO_EXTS = { mp3:1, m4a:1, aac:1, flac:1, wav:1, ogg:1, opus:1, wma:1 };
  var IMAGE_EXTS = { jpg:1, jpeg:1, png:1, gif:1, webp:1, bmp:1, avif:1, heic:1, heif:1 };
  var SUBTITLE_EXTS = { vtt:1, srt:1, ass:1, ssa:1, ttml:1, smi:1 };

  function guessKind(url) {
    if (!url) return '';
    var lower = url.toLowerCase();
    var noHash = lower.split('#')[0];
    var path = noHash.split('?')[0];
    var ext = extOf(path);
    if (ext === 'm3u8' || ext === 'm3u' || lower.indexOf('.m3u8') >= 0 ||
        lower.indexOf('format=m3u8') >= 0 || lower.indexOf('type=m3u8') >= 0) return 'hls';
    if (ext === 'mpd' || lower.indexOf('.mpd') >= 0 ||
        lower.indexOf('format=mpd') >= 0 || lower.indexOf('type=dash') >= 0) return 'dash';
    if (SUBTITLE_EXTS[ext]) return 'subtitle';
    if (IMAGE_EXTS[ext]) return 'image';
    if (ext === 'ts' || ext === 'm4s' || ext === 'm4f') return '__segment';
    if (lower.indexOf('/media-audio-') >= 0 ||
        lower.indexOf('mime_type=audio') >= 0 ||
        lower.indexOf('mimetype=audio') >= 0) return '';
    if (AUDIO_EXTS[ext]) return 'audio';
    if (DIRECT_EXTS[ext]) return 'direct';
    if (lower.indexOf('mime_type=video') >= 0 ||
        lower.indexOf('mimetype=video') >= 0 ||
        lower.indexOf('/media-video-') >= 0 ||
        lower.indexOf('/video/mp4') >= 0 ||
        lower.indexOf('format=mp4') >= 0) return 'direct';
    return '';
  }
  function kindFromContentType(raw) {
    if (!raw || typeof raw !== 'string') return '';
    var ct = raw.split(';')[0].trim().toLowerCase();
    if (!ct) return '';
    if (ct === 'application/vnd.apple.mpegurl' ||
        ct === 'application/x-mpegurl' ||
        ct === 'application/mpegurl' ||
        ct === 'audio/mpegurl' ||
        ct === 'audio/x-mpegurl') return 'hls';
    if (ct === 'application/dash+xml' ||
        ct === 'application/vnd.mpeg.dash.mpd' ||
        ct === 'video/vnd.mpeg.dash.mpd') return 'dash';
    if (ct === 'text/vtt' || ct === 'application/x-subrip' ||
        ct === 'text/srt' || ct === 'application/ttml+xml' ||
        ct === 'application/x-ttml+xml' || ct === 'text/ttml' ||
        ct === 'text/x-ass' || ct === 'text/x-ssa' ||
        ct === 'application/x-ass' || ct === 'application/x-ssa') return 'subtitle';
    if (ct.indexOf('image/') === 0) return 'image';
    if (ct.indexOf('audio/') === 0) return 'audio';
    if (ct === 'video/mp2t' || ct === 'video/iso.segment') return '__segment';
    if (ct.indexOf('video/') === 0 || ct === 'application/mp4') return 'direct';
    return '';
  }
  function normalizeContentType(raw) {
    if (!raw || typeof raw !== 'string') return '';
    return raw.split(';')[0].trim().toLowerCase();
  }
  function isTextLike(ct) {
    var t = normalizeContentType(ct);
    if (!t) return true;
    return t.indexOf('json') >= 0 || t.indexOf('javascript') >= 0 ||
      t.indexOf('ecmascript') >= 0 || t.indexOf('text/') === 0 ||
      t.indexOf('xml') >= 0 || t === 'application/x-www-form-urlencoded';
  }

  function reportMedia(payload) {
    try {
      if (!payload || !payload.url) return;
      var url = cleanUrl(payload.url);
      if (isIgnoredUrl(url)) return;
      var kind = payload.kind || guessKind(url);
      if (kind === '__segment') return;
      if (!kind && !payload.probe) return;
      // 同 URL 只升级一次：先用无 kind，后续有 kind/大小信息继续发送由 Dart 合并。
      var key = url + '|' + (kind || '?') + '|' + (payload.probe ? 'p' : '');
      if (seenMedia.has(key)) return;
      if (!kind && seenMedia.has(url + '|?|p')) return;
      seenMedia.add(key);
      if (!kind) seenMedia.add(url + '|?|p');
      var out = {
        url: url,
        kind: kind || '',
        contentType: payload.contentType || '',
        contentLength: payload.contentLength || 0,
        source: payload.source || '',
        title: payload.title || '',
        referer: location.href,
        pageTitle: document.title || '',
        probe: !!payload.probe
      };
      window.flutter_inappwebview.callHandler(
        'ugeMedia', JSON.stringify(out));
    } catch (e) {}
  }
  function reportAsset(kind, url, extra) {
    try {
      if (!url || typeof url !== 'string') return;
      var resolved = cleanUrl(url);
      if (isIgnoredUrl(resolved)) return;
      var key = kind + '|' + resolved;
      if (seenAsset.has(key)) return;
      seenAsset.add(key);
      var payload = Object.assign({
        kind: kind,
        url: resolved,
        width: 0,
        height: 0,
        contentType: '',
        title: '',
        referer: location.href,
        pageTitle: document.title || ''
      }, extra || {});
      window.flutter_inappwebview.callHandler(
        'ugeAsset', JSON.stringify(payload));
    } catch (e) {}
  }
  function reportImageCandidate(url, extra) {
    try {
      if (!url || typeof url !== 'string') return;
      var resolved = cleanUrl(url);
      if (isIgnoredUrl(resolved)) return;
      if (seenImageCandidate.has(resolved)) return;
      seenImageCandidate.add(resolved);
      var w = (extra && extra.width) || 0;
      var h = (extra && extra.height) || 0;
      if (w > 0 || h > 0) {
        if (w < 120 || h < 80) return;
        reportAsset('image', resolved, Object.assign({}, extra, {width: w, height: h}));
        return;
      }
      // 通过 Image 加载量尺寸，过滤小图标/像素。
      var img = new Image();
      img.onload = function() {
        try {
          var iw = img.naturalWidth || 0;
          var ih = img.naturalHeight || 0;
          if (iw >= 120 && ih >= 80) {
            reportAsset('image', resolved, Object.assign({}, extra || {}, {
              width: iw, height: ih
            }));
          }
        } catch (e) {}
      };
      img.onerror = function() {};
      img.src = resolved;
    } catch (e) {}
  }
  function reportSubtitleUrl(raw, source) {
    try {
      if (!raw || typeof raw !== 'string') return;
      var url = cleanUrl(raw);
      if (!url || isIgnoredUrl(url)) return;
      if (guessKind(url) === 'subtitle') {
        reportAsset('subtitle', url, {source: source || ''});
      }
    } catch (e) {}
  }
  function reportUrl(raw, source, extra) {
    if (!raw || typeof raw !== 'string') return;
    var url = cleanUrl(raw);
    if (!url || isIgnoredUrl(url)) return;
    var kind = guessKind(url);
    if (kind === '__segment') return;
    if (kind === 'image') {
      reportImageCandidate(url, extra);
      return;
    }
    if (kind === 'subtitle') {
      reportAsset('subtitle', url, {source: source || ''});
      return;
    }
    if (kind) {
      reportMedia(Object.assign({
        url: url, kind: kind, source: source || ''
      }, extra || {}));
      return;
    }
    if (source === 'video' || source === 'audio' || source === 'source' ||
        source === 'download' || source === 'meta') {
      if (candidateCount < MAX_CANDIDATES) {
        candidateCount++;
        reportMedia({
          url: url, kind: '', source: source, probe: true
        });
      }
    }
  }


  // 拦截 window.open：弹窗被禁用时直接返回 null（与 Downie 默认行为一致），
  // 同时上报给 Dart 显示“已拦截弹出窗口”。__ugeAllowPopups 由 Dart 在
  // document-start 注入，并在切换选项时动态更新。
  var origWindowOpen = window.open;
  if (typeof origWindowOpen === 'function') {
    window.open = function() {
      try {
        if (window.__ugeAllowPopups === false) {
          window.flutter_inappwebview.callHandler(
            'ugePopupAttempt', String(arguments[0] || ''));
          return null;
        }
      } catch (e) {}
      return origWindowOpen.apply(window, arguments);
    };
  }

  var MEDIA_EXT_RE = '(?:m3u8|m3u|mpd|mp4|m4v|webm|mkv|flv|mov|avi|3gp|mp3|m4a|aac|flac|wav|ogg|opus|wma|vtt|srt|ass|ssa|ttml|smi)';
  var ABS_MEDIA_RE = new RegExp(
    '(?:https?:)?(?:\\\\?/){2}[^\\s"\'<>\\\\]+?\\.' + MEDIA_EXT_RE +
    '(?:\\?[^\\s"\'<>\\\\]*)?', 'gi');
  var REL_MEDIA_RE = new RegExp(
    '["\']((?:/|\\.{1,2}/)[^"\'\\s<>\\\\]+?\\.' + MEDIA_EXT_RE +
    '(?:\\?[^"\'\\s<>]*)?)["\']', 'gi');

  function scanMediaText(text, baseUrl, source) {
    try {
      if (!text || typeof text !== 'string') return;
      if (text.length > MAX_TEXT_SCAN) text = text.substring(0, MAX_TEXT_SCAN);
      var normalized = text;
      try { normalized = text.replace(/\\\//g, '/'); } catch (e) {}
      var m;
      ABS_MEDIA_RE.lastIndex = 0;
      var found = 0;
      while ((m = ABS_MEDIA_RE.exec(normalized)) !== null && found < 80) {
        found++;
        var raw = m[0];
        var kind = guessKind(raw);
        if (kind === '__segment' || !kind) continue;
        if (kind === 'image') {
          reportImageCandidate(raw, {source: source || 'text'});
        } else if (kind === 'subtitle') {
          reportAsset('subtitle', raw, {source: source || 'text'});
        } else {
          reportMedia({url: raw, kind: kind, source: source || 'text'});
        }
      }
      REL_MEDIA_RE.lastIndex = 0;
      var relCount = 0;
      while ((m = REL_MEDIA_RE.exec(normalized)) !== null && relCount < 40) {
        relCount++;
        var candidate = m[1];
        try {
          var base = baseUrl || location.href;
          var resolved = new URL(candidate, base).href;
          var rk = guessKind(resolved);
          if (!rk || rk === '__segment') continue;
          if (rk === 'image') {
            reportImageCandidate(resolved, {source: source || 'text'});
          } else if (rk === 'subtitle') {
            reportAsset('subtitle', resolved, {source: source || 'text'});
          } else {
            reportMedia({url: resolved, kind: rk, source: source || 'text'});
          }
        } catch (e2) {}
      }
    } catch (e) {}
  }

  var URL_KEYS = {
    url:1, src:1, file:1, playurl:1, play_url:1, videourl:1, video_url:1,
    hlsurl:1, hls_url:1, mp4url:1, mp4_url:1, streamurl:1, stream_url:1,
    contenturl:1, manifest:1, playlist:1, m3u8:1, mpd:1, backupurl:1,
    backup_url:1, source:1, sources:1, video:1, media:1
  };
  function isMediaKey(key) {
    var k = String(key || '').toLowerCase();
    if (URL_KEYS[k]) return true;
    return k.indexOf('video') >= 0 || k.indexOf('play') >= 0 ||
      k.indexOf('stream') >= 0 || k.indexOf('hls') >= 0 ||
      k.indexOf('mp4') >= 0 || k.indexOf('m3u8') >= 0 ||
      k.indexOf('manifest') >= 0 || k.indexOf('subtitle') >= 0;
  }
  function isUrlLike(value) {
    return /^(https?:)?\/\//i.test(value) || value.charAt(0) === '/';
  }
  function scanJson(value, depth, state, key) {
    try {
      if (!value || depth > 10 || state.count > 3000) return;
      state.count++;
      if (typeof value === 'string') {
        var s = value.trim();
        if (!s) return;
        var kind = guessKind(s);
        if (kind && kind !== '__segment') {
          reportUrl(s, 'json');
          return;
        }
        if (isMediaKey(key) && s.length < 2048 && isUrlLike(s)) {
          if (candidateCount < MAX_CANDIDATES) {
            candidateCount++;
            reportMedia({
              url: cleanUrl(s), kind: '', source: 'json', probe: true
            });
          }
          return;
        }
        if (s.length > 20 && /\.(m3u8|mpd|mp4|m4v|mp3|m4a|vtt|srt|ass|ssa)(\?|["'\s]|$)/i.test(s)) {
          scanMediaText(s, location.href, 'json');
        }
        return;
      }
      if (Array.isArray(value)) {
        for (var i = 0; i < value.length && i < 200; i++) {
          scanJson(value[i], depth + 1, state, key);
        }
        return;
      }
      if (typeof value === 'object') {
        var keys = Object.keys(value);
        for (var k = 0; k < keys.length && k < 200; k++) {
          scanJson(value[keys[k]], depth + 1, state, keys[k]);
        }
      }
    } catch (e) {}
  }
  function scanJsonText(text, source) {
    try {
      if (!text || typeof text !== 'string') return;
      if (text.length > MAX_TEXT_BYTES) return;
      var trimmed = text.trim();
      if (!trimmed) return;
      if (trimmed.charAt(0) === '{' || trimmed.charAt(0) === '[') {
        try {
          scanJson(JSON.parse(trimmed), 0, {count: 0}, '');
        } catch (e) {}
      }
      scanMediaText(trimmed, location.href, source || 'json');
    } catch (e) {}
  }

  function inspectResponse(url, resp, source) {
    try {
      if (!resp) return;
      var finalUrl = absolute(resp.url || url);
      var ct = '';
      var len = 0;
      try { ct = resp.headers.get('content-type') || ''; } catch (e) {}
      try {
        var cl = resp.headers.get('content-length');
        if (cl) len = parseInt(cl, 10) || 0;
      } catch (e) {}
      var kind = kindFromContentType(ct) || guessKind(finalUrl);
      if (kind === '__segment') return;
      if (kind === 'image') {
        reportImageCandidate(finalUrl, {source: source || 'network', contentType: normalizeContentType(ct)});
        return;
      }
      if (kind === 'subtitle') {
        reportAsset('subtitle', finalUrl, {source: source || 'network', contentType: normalizeContentType(ct)});
        return;
      }
      if (kind) {
        reportMedia({
          url: finalUrl,
          kind: kind,
          contentType: normalizeContentType(ct),
          contentLength: len,
          source: source || 'network'
        });
        return;
      }
      // 无扩展名/未知类型：记录候选，交给 Dart HEAD/GET 探测。
      if ((resp.ok === undefined || resp.ok) && candidateCount < MAX_CANDIDATES) {
        var lowerFix = finalUrl.toLowerCase();
        if (lowerFix.indexOf('/__ladder/') >= 0) return;
        if (isTextLike(ct)) {
          // 文本/JSON 接口稍后读取 body 扫描媒体 URL。
        } else if (!ct && /\.(json|js)(\?|$)/i.test(lowerFix)) {
          // 无 content-type 的 JSON 接口也扫描。
        } else if (ct && ct.indexOf('octet-stream') < 0 && !ct) {
          return;
        }
      }
      if (isTextLike(ct)) {
        if (pendingTextScans >= 4) return;
        if (len > MAX_TEXT_BYTES) return;
        if (resp.bodyUsed) return;
        pendingTextScans++;
        try {
          var cloned = resp.clone();
          cloned.text().then(function(text) {
            try {
              pendingTextScans--;
              scanJsonText(text, source + 'Body');
            } catch (e) {}
          }, function() { pendingTextScans--; });
        } catch (e) {
          pendingTextScans--;
        }
      }
    } catch (e) {}
  }

  // ---------------- fetch / XHR ----------------
  var origFetch = window.fetch;
  if (origFetch) {
    window.fetch = function() {
      var input = arguments[0];
      var url = '';
      try {
        url = input && input.url ? input.url : String(input || '');
      } catch (e) {}
      try { reportUrl(url, 'fetch'); } catch (e) {}
      var p = origFetch.apply(this, arguments);
      try {
        if (p && typeof p.then === 'function') {
          p.then(function(resp) {
            try { inspectResponse(url, resp, 'fetch'); } catch (e) {}
          }, function() {});
        }
      } catch (e) {}
      return p;
    };
  }
  var origOpen = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function(method, url) {
    try {
      this.__ugeUrl = url;
      reportUrl(url, 'xhr');
    } catch (e) {}
    return origOpen.apply(this, arguments);
  };
  var origSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.send = function() {
    var xhr = this;
    try {
      if (!xhr.__ugeHooked) {
        xhr.__ugeHooked = true;
        xhr.addEventListener('load', function() {
          try {
            var url = xhr.responseURL || xhr.__ugeUrl || '';
            var ct = '';
            try { ct = xhr.getResponseHeader('content-type') || ''; } catch (e) {}
            var cl = 0;
            try {
              var clh = xhr.getResponseHeader('content-length');
              if (clh) cl = parseInt(clh, 10) || 0;
            } catch (e) {}
            var kind = kindFromContentType(ct) || guessKind(url);
            if (kind === '__segment') return;
            if (kind === 'image') {
              reportImageCandidate(url, {source: 'xhr', contentType: normalizeContentType(ct)});
              return;
            }
            if (kind === 'subtitle') {
              reportAsset('subtitle', url, {source: 'xhr', contentType: normalizeContentType(ct)});
              return;
            }
            if (kind) {
              reportMedia({
                url: url, kind: kind,
                contentType: normalizeContentType(ct),
                contentLength: cl, source: 'xhr'
              });
              return;
            }
            if (isTextLike(ct)) {
              try {
                var body = '';
                if (xhr.responseType === '' || xhr.responseType === 'text') {
                  body = xhr.responseText || '';
                } else if (xhr.responseType === 'json') {
                  scanJson(xhr.response, 0, {count: 0}, '');
                  return;
                }
                if (body) scanJsonText(body, 'xhrBody');
              } catch (e) {}
            }
          } catch (e) {}
        });
      }
    } catch (e) {}
    return origSend.apply(this, arguments);
  };

  // ---------------- DOM / media / subtitles / images ----------------
  var origSetAttr = Element.prototype.setAttribute;
  Element.prototype.setAttribute = function(name, value) {
    try {
      if (value && typeof value === 'string') {
        var lowerName = String(name || '').toLowerCase();
        if (lowerName === 'src' || lowerName === 'href' ||
            lowerName === 'data-src' || lowerName === 'data-original' ||
            lowerName === 'data-url' || lowerName === 'data-video' ||
            lowerName === 'data-file' || lowerName === 'poster') {
          reportUrl(value, 'attr');
        }
      }
    } catch (e) {}
    return origSetAttr.apply(this, arguments);
  };

  function scanDom() {
    try {
      var videos = document.querySelectorAll('video, audio');
      for (var i = 0; i < videos.length; i++) {
        var el = videos[i];
        var src = el.currentSrc || el.src || el.getAttribute('src') || '';
        if (src) reportUrl(src, el.tagName.toLowerCase());
        var poster = el.getAttribute('poster') || '';
        if (poster) reportImageCandidate(poster, {source: 'poster'});
        var sources = el.querySelectorAll('source');
        for (var j = 0; j < sources.length; j++) {
          var s = sources[j];
          var ssrc = s.src || s.getAttribute('src') || '';
          if (ssrc) reportUrl(ssrc, 'source');
        }
      }
      var metas = document.querySelectorAll(
        'meta[property="og:video"], meta[property="og:video:url"], ' +
        'meta[property="og:video:secure_url"], ' +
        'meta[name="twitter:player:stream"], ' +
        'meta[property="og:image"], meta[property="og:image:url"], ' +
        'meta[property="og:image:secure_url"]');
      for (var m = 0; m < metas.length; m++) {
        var content = metas[m].getAttribute('content') || '';
        if (content) reportUrl(content, 'meta');
      }
      var tracks = document.querySelectorAll('track');
      for (var t = 0; t < tracks.length; t++) {
        var tr = tracks[t];
        var tsrc = tr.src || tr.getAttribute('src') || '';
        if (tsrc) reportSubtitleUrl(tsrc, 'track');
      }
      var lazy = document.querySelectorAll(
        'img[data-src], img[data-original], img[data-lazy-src], ' +
        'source[srcset], [data-video], [data-video-src], [data-play], ' +
        '[data-file], [data-mp4], [data-url], [data-hls], [data-m3u8]');
      for (var l = 0; l < lazy.length; l++) {
        var node = lazy[l];
        var attrs = ['src', 'data-src', 'data-original', 'data-lazy-src',
          'data-video', 'data-video-src', 'data-play', 'data-file',
          'data-mp4', 'data-url', 'data-hls', 'data-m3u8', 'srcset'];
        for (var a = 0; a < attrs.length; a++) {
          var v = node.getAttribute(attrs[a]);
          if (!v) continue;
          if (attrs[a] === 'srcset') {
            v.split(',').forEach(function(part) {
              var u = part.trim().split(/\s+/)[0];
              if (u) reportUrl(u, 'attr');
            });
          } else {
            reportUrl(v, 'attr');
          }
        }
      }
      var anchors = document.querySelectorAll('a[href]');
      var anchorLimit = Math.min(anchors.length, 300);
      for (var k = 0; k < anchorLimit; k++) {
        var href = anchors[k].getAttribute('href') || '';
        if (href) {
          var hk = guessKind(href);
          if (hk && hk !== '__segment') reportUrl(href, 'anchor');
        }
      }
      var scripts = document.querySelectorAll('script');
      for (var sc = 0; sc < scripts.length; sc++) {
        var script = scripts[sc];
        if (script.src) {
          var sk = guessKind(script.src);
          if (sk && sk !== '__segment') reportUrl(script.src, 'script');
          continue;
        }
        var text = script.textContent || '';
        if (!text) continue;
        var hash = text.length + ':' + text.substring(0, 80);
        if (seenScriptText.has(hash)) continue;
        seenScriptText.add(hash);
        scanMediaText(text, location.href, 'script');
        if (text.length < MAX_TEXT_BYTES && text.indexOf('{') >= 0 &&
            (text.indexOf('url') >= 0 || text.indexOf('src') >= 0)) {
          // 一些站点把播放配置直接写在 script 里的 JSON 对象中。
          var m = text.match(/\{[\s\S]{20,200000}\}/);
          if (m) scanMediaText(m[0], location.href, 'script');
        }
      }
      var ld = document.querySelectorAll('script[type="application/ld+json"]');
      for (var d = 0; d < ld.length; d++) {
        try {
          scanJson(JSON.parse(ld[d].textContent || ''), 0, {count: 0}, '');
        } catch (e) {}
      }
    } catch (e) {}
  }

  function scanImages() {
    try {
      var imgs = document.querySelectorAll('img');
      for (var i = 0; i < imgs.length; i++) {
        var img = imgs[i];
        var src = img.currentSrc || img.src || img.getAttribute('data-original') ||
          img.getAttribute('data-src') || '';
        if (!src) continue;
        var w = img.naturalWidth || 0;
        var h = img.naturalHeight || 0;
        if (w > 0 || h > 0) {
          if (w >= 120 && h >= 80) {
            reportImageCandidate(src, {width: w, height: h, source: 'img'});
          }
        } else if (guessKind(src) === 'image') {
          reportImageCandidate(src, {source: 'img'});
        }
      }
    } catch (e) {}
  }

  // ---------------- performance ----------------
  function inspectPerfEntry(entry) {
    try {
      if (!entry) return;
      var name = entry.name || '';
      if (!name || seenPerf.has(name)) return;
      seenPerf.add(name);
      if (name.toLowerCase().indexOf('/__ladder/') >= 0) return;
      var kind = guessKind(name);
      if (kind === '__segment') return;
      if (kind === 'image') {
        reportImageCandidate(name, {source: 'perf'});
      } else if (kind === 'subtitle') {
        reportAsset('subtitle', name, {source: 'perf'});
      } else if (kind) {
        reportMedia({url: name, kind: kind, source: 'perf'});
      } else if (entry.initiatorType === 'video' ||
                 entry.initiatorType === 'audio') {
        if (candidateCount < MAX_CANDIDATES) {
          candidateCount++;
          reportMedia({url: name, kind: '', source: 'perf', probe: true});
        }
      }
    } catch (e) {}
  }
  try {
    var po = new PerformanceObserver(function(list) {
      try {
        var entries = list.getEntries();
        for (var i = 0; i < entries.length; i++) inspectPerfEntry(entries[i]);
      } catch (e) {}
    });
    po.observe({entryTypes: ['resource']});
  } catch (e) {}
  setInterval(function() {
    try {
      var entries = performance.getEntriesByType('resource');
      for (var i = 0; i < entries.length; i++) inspectPerfEntry(entries[i]);
    } catch (e) {}
  }, 1500);

  // ---------------- media events / autoplay ----------------
  document.addEventListener('playing', function(e) {
    try { reportUrl(e.target.currentSrc || e.target.src || '', 'video'); } catch (e) {}
  }, true);
  document.addEventListener('loadedmetadata', function(e) {
    try { reportUrl(e.target.currentSrc || e.target.src || '', 'video'); } catch (e) {}
  }, true);
  document.addEventListener('loadstart', function(e) {
    try {
      if (e.target && (e.target.tagName === 'VIDEO' || e.target.tagName === 'AUDIO')) {
        reportUrl(e.target.currentSrc || e.target.src || '', 'video');
      }
    } catch (err) {}
  }, true);

  setInterval(function() {
    try {
      if (!window.__ugeAutoPlay) return;
      document.querySelectorAll('video, audio').forEach(function(v) {
        if (v.paused && !v.ended) v.play().catch(function(){});
      });
    } catch (e) {}
  }, 1500);
  setInterval(scanDom, 2000);
  setInterval(scanImages, 2200);

  scanDom();
  scanImages();
  try {
    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', function() {
        try { scanDom(); scanImages(); } catch (e) {}
      });
    }
  } catch (e) {}
})();
''';

/// 页面静音脚本：document-start 注入所有 frame。
///
/// 对应 Downie 的 `setMuted`：主窗口切换静音时通过 `postMessage` 广播到
/// 所有 iframe，并拦截 play/playing/loadedmetadata 等事件，防止页面在
/// 播放时把 `muted` 改回 false。新加载的 iframe 会向父 frame 查询当前状态。
const String kUgeMuteJs = r"""
(function() {
  if (window.__ugeMuteInstalled) return;
  window.__ugeMuteInstalled = true;

  function isMedia(el) {
    return !!el && (el.tagName === 'VIDEO' || el.tagName === 'AUDIO');
  }
  function apply(el) {
    try {
      if (window.__ugeMuted && isMedia(el)) el.muted = true;
    } catch (e) {}
  }
  function applyAll() {
    try {
      document.querySelectorAll('video, audio').forEach(apply);
    } catch (e) {}
  }
  function setMutedAll(flag) {
    try {
      document.querySelectorAll('video, audio').forEach(function(m) {
        m.muted = flag;
      });
    } catch (e) {}
  }
  document.addEventListener('play', function(e) { apply(e.target); }, true);
  document.addEventListener('playing', function(e) { apply(e.target); }, true);
  document.addEventListener('loadedmetadata', function(e) { apply(e.target); }, true);
  document.addEventListener('loadstart', function(e) { apply(e.target); }, true);
  window.addEventListener('message', function(ev) {
    var d = ev.data;
    if (!d || typeof d !== 'object') return;
    if (typeof d.__ugeMute === 'boolean') {
      window.__ugeMuted = d.__ugeMute;
      setMutedAll(d.__ugeMute);
      for (var i = 0; i < window.frames.length; i++) {
        try { window.frames[i].postMessage(d, '*'); } catch (e) {}
      }
    } else if (d.__ugeMuteQuery) {
      try { ev.source.postMessage({__ugeMute: !!window.__ugeMuted}, '*'); } catch (e) {}
    }
  });
  setInterval(applyAll, 1000);
  applyAll();
  try {
    if (window.parent && window.parent !== window) {
      window.parent.postMessage({__ugeMuteQuery: true}, '*');
    }
  } catch (e) {}
})();
""";

/// 兼容层脚本：只在缺失时补齐 Safari/WKWebView 常见 API。
///
/// 原则：优先委托给浏览器已有的带前缀实现（webkit*），没有真实实现时提供
/// 与原生能力一致的安全失败行为，不注册永远成功的假 API。
const String kUgeCompatibilityJs = r'''
(function() {
  if (window.__downloUgeCompatInstalled) return;
  window.__downloUgeCompatInstalled = true;

  function has(obj, name) {
    try { return obj != null && obj[name] !== undefined && obj[name] !== null; }
    catch (e) { return false; }
  }
  function provide(obj, name, value) {
    if (obj == null || has(obj, name)) return false;
    try {
      Object.defineProperty(obj, name, {
        value: value, writable: true, configurable: true, enumerable: false
      });
      return true;
    } catch (e) {
      try {
        obj[name] = value;
        return obj[name] === value;
      } catch (e2) { return false; }
    }
  }
  function provideGetter(obj, name, getter) {
    if (obj == null || has(obj, name)) return false;
    try {
      Object.defineProperty(obj, name, {
        get: getter, configurable: true, enumerable: false
      });
      return true;
    } catch (e) { return false; }
  }

  // Safari 身份对象（部分站点会检测 window.safari / SafariRemoteNotification）
  try {
    function SafariRemoteNotification() {}
    SafariRemoteNotification.prototype.toString = function() {
      return '[object SafariRemoteNotification]';
    };
    SafariRemoteNotification.prototype.permission = function() {
      return { deviceToken: null, permission: 'denied' };
    };
    SafariRemoteNotification.prototype.requestPermission = function(url, id, params, cb) {
      if (typeof cb === 'function') cb({ deviceToken: null, permission: 'denied' });
    };
    provide(window, 'SafariRemoteNotification', SafariRemoteNotification);
    if (!has(window, 'safari')) {
      provide(window, 'safari', {
        pushNotification: new SafariRemoteNotification()
      });
    } else if (window.safari && !has(window.safari, 'pushNotification')) {
      provide(window.safari, 'pushNotification', new SafariRemoteNotification());
    }
  } catch (e) {}

  // requestIdleCallback / cancelIdleCallback 成对补齐
  try {
    if (!has(window, 'requestIdleCallback')) {
      var idleTimers = new Map();
      var idleSeq = 0;
      window.requestIdleCallback = function(cb, options) {
        var start = Date.now();
        var timeout = options && typeof options.timeout === 'number' ? options.timeout : 50;
        var id = ++idleSeq;
        var timer = setTimeout(function() {
          idleTimers.delete(id);
          var deadline = {
            didTimeout: false,
            timeRemaining: function() { return Math.max(0, 50 - (Date.now() - start)); }
          };
          cb(deadline);
        }, Math.min(Math.max(timeout, 1), 50));
        idleTimers.set(id, timer);
        return id;
      };
      window.cancelIdleCallback = function(id) {
        var t = idleTimers.get(id);
        if (t) { clearTimeout(t); idleTimers.delete(id); }
      };
    }
  } catch (e) {}

  // 标准 Fullscreen API -> WebKit 前缀实现
  try {
    if (!has(Element.prototype, 'requestFullscreen') &&
        has(Element.prototype, 'webkitRequestFullscreen')) {
      Element.prototype.requestFullscreen = function() {
        return this.webkitRequestFullscreen.apply(this, arguments);
      };
    }
    if (!has(Document.prototype, 'exitFullscreen') &&
        has(Document.prototype, 'webkitExitFullscreen')) {
      Document.prototype.exitFullscreen = function() {
        return this.webkitExitFullscreen.apply(this, arguments);
      };
    }
    if (!has(Document.prototype, 'fullscreenElement') &&
        has(Document.prototype, 'webkitFullscreenElement')) {
      provideGetter(Document.prototype, 'fullscreenElement', function() {
        return this.webkitFullscreenElement;
      });
    }
    if (!has(Document.prototype, 'fullscreenEnabled') &&
        has(Document.prototype, 'webkitFullscreenEnabled')) {
      provideGetter(Document.prototype, 'fullscreenEnabled', function() {
        return this.webkitFullscreenEnabled;
      });
    }
  } catch (e) {}

  // Picture-in-Picture -> WebKit presentation mode（仅视频元素）
  try {
    var videoProto = window.HTMLVideoElement && HTMLVideoElement.prototype;
    if (videoProto && !has(videoProto, 'requestPictureInPicture') &&
        has(videoProto, 'webkitSetPresentationMode')) {
      videoProto.requestPictureInPicture = function() {
        try {
          this.webkitSetPresentationMode('picture-in-picture');
          return Promise.resolve({});
        } catch (e) {
          return Promise.reject(e);
        }
      };
      if (!has(videoProto, 'exitPictureInPicture')) {
        videoProto.exitPictureInPicture = function() {
          try {
            this.webkitSetPresentationMode('inline');
            return Promise.resolve();
          } catch (e) {
            return Promise.reject(e);
          }
        };
      }
    }
  } catch (e) {}

  // legacy getUserMedia -> navigator.mediaDevices.getUserMedia
  try {
    var nav = navigator;
    if (!has(nav, 'mediaDevices') && typeof nav.webkitGetUserMedia === 'function') {
      var legacy = nav.webkitGetUserMedia.bind(nav);
      var getUserMedia = function(constraints) {
        return new Promise(function(resolve, reject) {
          legacy(constraints, resolve, reject);
        });
      };
      provide(nav, 'mediaDevices', {
        getUserMedia: getUserMedia,
        enumerateDevices: function() { return Promise.resolve([]); }
      });
    }
  } catch (e) {}

  // 常见平台缺口：CSS.supports 兼容、window.chrome 占位（仅当不存在）
  try {
    if (!has(window, 'chrome')) {
      provide(window, 'chrome', { runtime: undefined, loadTimes: function() { return {}; } });
    }
  } catch (e) {}
})();
''';
