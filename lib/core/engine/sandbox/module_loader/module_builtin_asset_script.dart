/// 内置资产（`hiker://assets/*`）模块直达与 `crypto-java.js` 自检脚本片段。
class ModuleBuiltinAssetScript {
  ModuleBuiltinAssetScript._();

  static String buildBranchSnippet() => r'''
          if (isBuiltinAsset) {
            try {
              var assetCode = sendMessage('__native_getPageByRuleAndPath', JSON.stringify({
                rule: '',
                path: pathStr
              }));
              if (assetCode && typeof assetCode === 'string' && assetCode.trim().length > 0) {
                var assetRes = _evalModuleSource(assetCode, cleanPath, mergedOptions, 'builtinAsset', isInlineRequire);
                if (pathStr.indexOf('crypto-java.js') !== -1) {
                  var hasData = !!(assetRes && assetRes.Data && typeof assetRes.Data.parseUTF8 === 'function');
                  var hasAes = !!(assetRes && assetRes.AES && typeof assetRes.AES.decrypt === 'function');
                  var keyList = assetRes ? Object.keys(assetRes).join(',') : '(null)';
                  if (!hasData || !hasAes) {
                    var evalDetail = (global.__moduleEvalErrors && global.__moduleEvalErrors[cleanPath])
                        ? String(global.__moduleEvalErrors[cleanPath]).slice(0, 220)
                        : '';
                    var checkMsg = '[Crypto] module self-check failed: keys=' + keyList
                        + ' Data=' + (assetRes && assetRes.Data ? typeof assetRes.Data : 'missing')
                        + ' Data.parseUTF8=' + (assetRes && assetRes.Data ? typeof assetRes.Data.parseUTF8 : 'missing')
                        + ' AES=' + (assetRes && assetRes.AES ? typeof assetRes.AES : 'missing')
                        + ' AES.decrypt=' + (assetRes && assetRes.AES ? typeof assetRes.AES.decrypt : 'missing')
                        + (evalDetail ? ' evalErr=' + evalDetail : '');
                    try { sendMessage('__native_log', checkMsg); } catch (_) {}
                    throw new Error(checkMsg);
                  }
                  try {
                    sendMessage('__native_log', '[Crypto] module self-check ok: keys=' + keyList
                        + ' Data.parseUTF8=function AES.decrypt=function');
                  } catch (_) {}
                }
                return assetRes;
              }
              log('[require] builtin asset empty: ' + pathStr);
            } catch (assetErr) {
              if (String(assetErr).indexOf('[Crypto] module self-check failed') !== -1) throw assetErr;
              log('[require] builtin asset error: ' + assetErr);
            }
          }
''';
}
