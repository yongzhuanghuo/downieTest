/// 内置浏览器的反调试盾（document-start 注入）。
///
/// 不少视频站会引入 `disable-devtool`：它把 `console.log(对象)` 时发生的
/// `toString()` 调用当作「开发者工具已打开」（DateToString / FuncToString，
/// 即 type 3 / 4）。flutter_inappwebview 会在 document-start 注入 console
/// 转发脚本，把日志参数逐个拼成字符串发给 Dart —— 拼字符串正好调用
/// `toString()`，于是站点误判、弹 `devtool opened!` 并跳转到广告页
/// （kkys20.com 的脚本会跳到 baidu.com）。
///
/// 这里在页面脚本之前：
/// 1. 把 `DisableDevtool` 变成空函数，并阻止库覆盖该全局；
/// 2. 把 console 方法换成不做对象序列化的空实现，避免误导检测。
const String kWebViewAntiDebugJs = r'''
(function () {
  try {
    Object.defineProperty(window, 'DisableDevtool', {
      configurable: false,
      get: function () { return function () {}; },
      set: function () {}
    });
  } catch (e) {}

  var noop = function () {};
  ['log', 'debug', 'info', 'warn', 'error', 'table', 'dir', 'trace']
    .forEach(function (name) {
      try {
        Object.defineProperty(console, name, {
          configurable: false,
          get: function () { return noop; },
          set: function () {}
        });
      } catch (e) {
        try { console[name] = noop; } catch (e2) {}
      }
    });
})();
''';
