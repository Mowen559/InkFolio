#!/usr/bin/env node
/**
 * 海阔视界 (HikerView) 规则轻量沙箱全链路仿真测试工具 (Rule Sandbox Emulator & Tester)
 *
 * 功能:
 * 1. 模拟海阔视界真实运行时环境 (request, post, pdfh, pdfa, pd, setResult, setItem, getItem, input 等)
 * 2. 真实发起网络请求，执行 find_rule、search_find、detail_find_rule、@lazyRule 与 @rule= 级联下潜
 * 3. 校验并高亮输出各阶段解析出的条目数、大剧名、选集列表与最终播放直链 (.m3u8 / .mp4)
 * 4. 内置 AI 错误诊断器：若选择器失效或播放解析失败，自动嗅探目标 HTML 提取推荐候选 Class/正则
 * 5. 五星级质量评分 (5-Star Quality Rating) 与 JSON 结构化报告输出
 *
 * 用法:
 * node test-rule.cjs <规则文件.json> [--stage all|find|search|detail|lazy] [--keyword "搜索词"] [--json]
 * 或代码引入: const { testRule } = require('./test-rule.cjs');
 */

const fs = require('fs');
const path = require('path');
const vm = require('vm');
const { spawnSync } = require('child_process');

let cheerio = null;
try {
  const candidates = [
    path.resolve(__dirname, '../../../../deepcloud-ui/node_modules/cheerio'),
    path.resolve(__dirname, '../../../deepcloud-ui/node_modules/cheerio'),
    path.resolve(process.cwd(), 'deepcloud-ui/node_modules/cheerio'),
    path.resolve(process.cwd(), 'node_modules/cheerio')
  ];
  for (const p of candidates) {
    if (fs.existsSync(p)) {
      cheerio = require(p);
      break;
    }
  }
  if (!cheerio) cheerio = require('cheerio');
} catch (_) {}

let hikerShims = null;
try {
  const shimCandidates = [
    path.resolve(__dirname, '../../../../packages/hiker-shims'),
    path.resolve(__dirname, '../../../packages/hiker-shims'),
    path.resolve(process.cwd(), 'packages/hiker-shims')
  ];
  for (const p of shimCandidates) {
    if (fs.existsSync(p)) {
      hikerShims = require(p);
      break;
    }
  }
  if (!hikerShims) hikerShims = require('@deepcloud/hiker-shims');
} catch (_) {}


/**
 * 健壮的同步 HTTP/HTTPS 请求网络器（对齐海阔同步 request(url, options) 契约）
 * 支持 GET/POST、自动跟随 301/302 重定向、自定义 Headers 与超时保护
 */
function syncRequest(url, options = {}) {
  const headers = options.headers || {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
    'Referer': url
  };
  const method = (options.method || 'GET').toUpperCase();
  const body = typeof options.body === 'string' ? options.body : (options.body ? JSON.stringify(options.body) : '');

  // 独立子进程执行请求，自带重定向递归跟随
  const script = `
    const http = require('http');
    const https = require('https');
    const { URL } = require('url');

    function fetchUrl(targetUrl, currentMethod, currentHeaders, currentBody, redirectsLeft) {
      if (redirectsLeft <= 0) {
        process.stderr.write('Too many redirects');
        process.exit(1);
      }
      try {
        const u = new URL(targetUrl);
        const isHttps = u.protocol === 'https:';
        const client = isHttps ? https : http;
        const reqHeaders = { ...currentHeaders };
        if (currentBody && !reqHeaders['Content-Length']) {
          reqHeaders['Content-Length'] = Buffer.byteLength(currentBody);
        }

        const req = client.request(u, {
          method: currentMethod,
          headers: reqHeaders,
          timeout: 12000
        }, res => {
          if (res.statusCode >= 300 && res.statusCode < 400 && res.headers.location) {
            const nextUrl = new URL(res.headers.location, targetUrl).href;
            res.resume();
            return fetchUrl(nextUrl, 'GET', currentHeaders, '', redirectsLeft - 1);
          }
          const chunks = [];
          res.on('data', c => chunks.push(c));
          res.on('end', () => {
            const buf = Buffer.concat(chunks);
            process.stdout.write(buf);
          });
        });
        req.on('error', e => {
          process.stderr.write(e.message);
          process.exit(1);
        });
        req.on('timeout', () => {
          req.destroy(new Error('Request timeout (12s)'));
        });
        if (currentBody) {
          req.write(currentBody);
        }
        req.end();
      } catch (err) {
        process.stderr.write(err.message);
        process.exit(1);
      }
    }

    fetchUrl(${JSON.stringify(url)}, ${JSON.stringify(method)}, ${JSON.stringify(headers)}, ${JSON.stringify(body)}, 5);
  `;

  try {
    const res = spawnSync('node', ['-e', script], {
      encoding: 'utf8',
      maxBuffer: 15 * 1024 * 1024,
      timeout: 18000
    });
    if (res.status !== 0) {
      throw new Error(res.stderr || `Exit code ${res.status}`);
    }
    return res.stdout || '';
  } catch (err) {
    throw new Error(`网络请求失败 [${url}]: ${err.message}`);
  }
}

/**
 * 构造海阔标准 CSS/DOM 解析环境 (pdfa, pdfh, pd)
 */
function createHikerParser() {
  if (hikerShims && typeof hikerShims.createHikerParser === 'function') {
    return hikerShims.createHikerParser({ cheerio });
  }
  if (cheerio) {
    return {
      pdfa: (html, selector) => {
        if (!html || !selector) return [];
        try {
          const $ = cheerio.load(typeof html === 'string' ? html : String(html));
          const res = [];
          $(selector).each((_, el) => {
            res.push($.html(el));
          });
          return res;
        } catch (_) {
          return [];
        }
      },
      pdfh: (html, selector) => {
        if (!html || !selector) return '';
        try {
          const parts = selector.split('&&');
          const css = parts[0].trim();
          const attr = parts[1] ? parts[1].trim() : 'Text';
          const $ = cheerio.load(typeof html === 'string' ? html : String(html));
          const el = css ? $(css).first() : $.root();
          if (el.length === 0) return '';
          if (attr.toLowerCase() === 'text') return el.text().trim();
          if (attr.toLowerCase() === 'html') return el.html() || '';
          return el.attr(attr) || '';
        } catch (_) {
          return '';
        }
      },
      pd: (html, selector, baseUrl) => {
        if (!html || !selector) return '';
        try {
          const parts = selector.split('&&');
          const css = parts[0].trim();
          const attr = parts[1] ? parts[1].trim() : 'href';
          const $ = cheerio.load(typeof html === 'string' ? html : String(html));
          const el = css ? $(css).first() : $.root();
          if (el.length === 0) return '';
          const raw = el.attr(attr) || '';
          if (!raw) return '';
          try {
            return new URL(raw, baseUrl).href;
          } catch (_) {
            return raw;
          }
        } catch (_) {
          return '';
        }
      }
    };
  }

  // 若未加载 cheerio，提供轻量正则解析降级
  return {
    pdfa: (html, sel) => {
      const tag = (sel.match(/^[a-z0-9]+/i) || ['div'])[0];
      const re = new RegExp(`<${tag}[^>]*>[\\s\\S]*?<\\/${tag}>`, 'gi');
      return (String(html || '')).match(re) || [];
    },
    pdfh: (html, sel) => {
      const s = String(html || '');
      if (sel.includes('&&Text')) return s.replace(/<[^>]+>/g, '').trim();
      const attrMatch = sel.match(/&&([a-zA-Z0-9_\-]+)/);
      if (attrMatch) {
        const attr = attrMatch[1];
        const m = s.match(new RegExp(`${attr}=["']([^"']+)["']`, 'i'));
        return m ? m[1] : '';
      }
      return '';
    },
    pd: (html, sel, base) => {
      const val = createHikerParser().pdfh(html, sel);
      try { return new URL(val, base).href; } catch (_) { return val; }
    }
  };
}

/**
 * AI 自愈诊断器：当选择器无数据时，分析目标 HTML 提取可能的高频容器 Class
 */
function inspectHtmlForCandidateSelectors(html, failedSelector) {
  if (!html || !cheerio) return [];
  try {
    const $ = cheerio.load(html);
    const classCount = {};
    $('[class]').each((_, el) => {
      const cls = $(el).attr('class') || '';
      cls.split(/\s+/).forEach(c => {
        if (c && c.length > 2 && !c.includes('active') && !c.includes('show') && !c.includes('hide')) {
          classCount['.' + c] = (classCount['.' + c] || 0) + 1;
        }
      });
    });

    // 寻找出现频次 >= 2 的可能容器 class（按频次倒序）
    const sorted = Object.entries(classCount)
      .filter(([name, cnt]) => cnt >= 2 && cnt <= 60 && (name.includes('item') || name.includes('card') || name.includes('poster') || name.includes('list') || name.includes('vod') || name.includes('box')))
      .sort((a, b) => b[1] - a[1])
      .slice(0, 5)
      .map(([name, cnt]) => `${name} (命中 ${cnt} 处)`);

    return sorted;
  } catch (_) {
    return [];
  }
}

/**
 * 执行单段 JS 规则代码（支持 setResult、return 两种求值协议）
 */
function runJsInSandbox(codeStr, inputVal, extraCtx = {}) {
  let resultOutput = null;
  const storage = {};
  const parser = createHikerParser();

  const sandbox = {};
  if (hikerShims && typeof hikerShims.attachHikerCoreBuiltins === 'function') {
    hikerShims.attachHikerCoreBuiltins(sandbox, {
      httpRequest: (u, opt) => syncRequest(u, opt),
      storage: {
        data: storage,
        setItem: (k, v) => { storage[k] = v; },
        getItem: (k, def) => (storage[k] !== undefined ? storage[k] : def),
        clearItem: (k) => { delete storage[k]; }
      },
      toast: (msg) => { if (!extraCtx.silent) console.log('  [Toast]:', msg); }
    }, {
      input: inputVal,
      MY_URL: inputVal,
      MY_PAGE: extraCtx.MY_PAGE || 1,
      MY_CATE: extraCtx.cate || '',
      MY_KEYWORD: extraCtx.keyword || '',
      KEYWORD: extraCtx.keyword || ''
    });
  }
  Object.assign(sandbox, {
    input: inputVal,
    MY_URL: inputVal,
    MY_PAGE: extraCtx.MY_PAGE || 1,
    MY_CATE: extraCtx.cate || '',
    MY_KEYWORD: extraCtx.keyword || '',
    KEYWORD: extraCtx.keyword || '',
    request: (u, opt) => syncRequest(u, opt),
    post: (u, opt) => syncRequest(u, { ...(opt || {}), method: 'POST' }),
    pdfa: parser.pdfa,
    pdfh: parser.pdfh,
    pd: parser.pd,
    setResult: (res) => { resultOutput = res; },
    setItem: (k, v) => { storage[k] = v; },
    getItem: (k, defaultVal) => (storage[k] !== undefined ? storage[k] : defaultVal),
    clearItem: (k) => { delete storage[k]; },
    toast: (msg) => { if (!extraCtx.silent) console.log('  [Toast]:', msg); },
    showLoading: () => {},
    hideLoading: () => {},
    console: {
      log: (...args) => { if (!extraCtx.silent) console.log('  [Rule Log]:', ...args); },
      warn: (...args) => { if (!extraCtx.silent) console.warn('  [Rule Warn]:', ...args); },
      error: (...args) => { if (!extraCtx.silent) console.error('  [Rule Error]:', ...args); }
    },
    ...extraCtx
  });

  let cleanCode = codeStr.trim();
  if (cleanCode.startsWith('.js:')) cleanCode = cleanCode.slice(4).trim();
  else if (cleanCode.startsWith('js:')) cleanCode = cleanCode.slice(3).trim();

  // 若代码以自执行函数 (function(){...})() 或 (() => { ... })() 结尾且有返回值
  const isIIFE = /^\s*\(?\s*(?:function|\([^)]*\)\s*=>)/.test(cleanCode);
  const wrapper = isIIFE 
    ? `(function(){\n  return (${cleanCode});\n})()`
    : `(function(){\n${cleanCode}\n})()`;

  const script = new vm.Script(wrapper);
  const context = vm.createContext(sandbox);
  const evalRet = script.runInContext(context, { timeout: 20000 });

  return resultOutput !== null ? resultOutput : evalRet;
}

/**
 * 主执行测试流程
 */
async function testRule(ruleContent, options = {}) {
  const stage = options.stage || 'all';
  const keyword = options.keyword || '凡人';
  const isJson = options.json || false;

  let rule = null;
  if (typeof ruleContent === 'string') {
    rule = JSON.parse(ruleContent);
  } else {
    rule = ruleContent;
  }

  const report = {
    ruleTitle: rule.title || '未命名规则',
    stages: {},
    qualityScore: 0,
    totalMaxScore: 5,
    issues: [],
    warnings: [],
    suggestions: []
  };

  let firstDetailUrl = '';
  let firstLazyUrl = '';
  let rawHomeHtml = '';

  // ================= 阶段 1: 测试 find_rule (首页/分类抓取) =================
  if (stage === 'all' || stage === 'find') {
    const firstClassUrl = (rule.class_url ? rule.class_url.split('&')[0] : '1');
    const targetUrl = (rule.url || '')
      .replace(/fyclass/g, firstClassUrl)
      .replace(/fypage/g, '1')
      .replace(/\[.*?\]/, ''); // 去除 [firstPage] 声明

    report.stages.find = {
      targetUrl,
      success: false,
      count: 0,
      sample: null
    };

    try {
      const items = runJsInSandbox(rule.find_rule, targetUrl, { cate: firstClassUrl, silent: isJson });
      if (!Array.isArray(items)) {
        report.issues.push(`find_rule 未返回合法卡片数组 (返回类型: ${typeof items})`);
      } else if (items.length === 0) {
        report.issues.push(`find_rule 执行成功但解析出 0 个卡片，疑似选择器失效`);
        // 尝试诊断 HTML 提取候选类名
        try {
          rawHomeHtml = syncRequest(targetUrl);
          const candidates = inspectHtmlForCandidateSelectors(rawHomeHtml, '');
          if (candidates.length > 0) {
            report.suggestions.push(`【AI自愈线索】首页未提取到卡片。检测到目标页面中候选容器 Class: [${candidates.join(', ')}]，建议调整选择器`);
          }
        } catch (_) {}
      } else {
        report.stages.find.success = true;
        report.stages.find.count = items.length;
        report.stages.find.sample = {
          title: items[0].title,
          desc: items[0].desc,
          pic_url: items[0].pic_url,
          url: items[0].url,
          col_type: items[0].col_type
        };

        // 提取第一个有效详情页链接
        const validDetailItem = items.find(it => it.url && (it.url.startsWith('http') || it.url.includes('@rule=')));
        if (validDetailItem) {
          firstDetailUrl = validDetailItem.url;
        }
      }
    } catch (err) {
      report.issues.push(`find_rule 执行抛错: ${err.message}`);
    }
  }

  // ================= 阶段 2: 测试 search_find (全局搜索链路) =================
  if ((stage === 'all' || stage === 'search') && rule.search_url && (rule.search_find || rule.searchFind || rule.search_rule)) {
    const searchCode = rule.search_find || rule.searchFind || rule.search_rule;
    const testSearchUrl = rule.search_url
      .replace(/\*\*/g, encodeURIComponent(keyword))
      .replace(/fypage/g, '1');

    report.stages.search = {
      testKeyword: keyword,
      targetUrl: testSearchUrl,
      success: false,
      count: 0,
      sample: null
    };

    try {
      const searchItems = runJsInSandbox(searchCode, testSearchUrl, { keyword, silent: isJson });
      if (!Array.isArray(searchItems)) {
        report.warnings.push(`search_find 未返回合法数组 (返回类型: ${typeof searchItems})`);
      } else if (searchItems.length === 0) {
        report.warnings.push(`搜索词 "${keyword}" 未检索到卡片数据`);
      } else {
        report.stages.search.success = true;
        report.stages.search.count = searchItems.length;
        report.stages.search.sample = {
          title: searchItems[0].title,
          desc: searchItems[0].desc,
          url: searchItems[0].url
        };
      }
    } catch (searchErr) {
      report.warnings.push(`search 搜索执行异常: ${searchErr.message}`);
    }
  }

  // ================= 阶段 3: 测试 detail_find_rule (二级详情与选集) =================
  const detailUrl = options.detailUrl || firstDetailUrl;
  if ((stage === 'all' || stage === 'detail') && detailUrl && rule.detail_find_rule) {
    report.stages.detail = {
      detailUrl,
      success: false,
      totalCount: 0,
      episodesCount: 0,
      hasSeriesTitleCard: false,
      linesCount: 0
    };

    try {
      const detailItems = runJsInSandbox(rule.detail_find_rule, detailUrl, { silent: isJson });
      if (!Array.isArray(detailItems)) {
        report.issues.push(`detail_find_rule 未返回合法数组 (返回类型: ${typeof detailItems})`);
      } else if (detailItems.length === 0) {
        report.issues.push(`detail_find_rule 解析出 0 个节点，详情页解析失败`);
      } else {
        report.stages.detail.success = true;
        report.stages.detail.totalCount = detailItems.length;

        // 剧名保护契约检测
        const seriesCard = detailItems.find(it => it.title && (it.title.includes('剧名') || it.col_type === 'pic_1_card'));
        if (seriesCard) {
          report.stages.detail.hasSeriesTitleCard = true;
        } else {
          report.warnings.push('详情页缺少标准大剧名卡片 ("剧名：" 或 pic_1_card)，可能影响历史记录与首页回显');
        }

        // 线路检测
        const lines = detailItems.filter(it => it.col_type === 'text_1');
        report.stages.detail.linesCount = lines.length;

        // 选集列表检测
        const epList = detailItems.filter(it => it.url && (it.url.includes('@lazyRule=') || it.url.startsWith('lazy:')));
        report.stages.detail.episodesCount = epList.length;

        if (epList.length > 0) {
          firstLazyUrl = epList[0].url;
        }
      }
    } catch (detailErr) {
      report.issues.push(`detail_find_rule 执行抛错: ${detailErr.message}`);
    }
  }

  // ================= 阶段 4: 测试 @lazyRule 选集直链求值解析 =================
  const lazyTarget = options.lazyUrl || firstLazyUrl;
  if ((stage === 'all' || stage === 'lazy') && lazyTarget) {
    report.stages.lazy = {
      targetUrl: lazyTarget.slice(0, 80) + '...',
      success: false,
      playUrl: '',
      isDirectStream: false
    };

    try {
      let pageUrl = lazyTarget;
      let lazyCode = '';

      if (lazyTarget.includes('@lazyRule=')) {
        const parts = lazyTarget.split('@lazyRule=');
        pageUrl = parts[0];
        lazyCode = parts.slice(1).join('@lazyRule=');
      } else if (lazyTarget.startsWith('lazy:')) {
        pageUrl = lazyTarget.slice(5);
        lazyCode = rule.lazy || '';
      }

      if (!lazyCode) {
        report.warnings.push('选集条目未提供内联 @lazyRule 代码');
      } else {
        const playResult = runJsInSandbox(lazyCode, pageUrl, { input: pageUrl, MY_URL: pageUrl, silent: isJson });
        const resolvedUrl = typeof playResult === 'string' ? playResult : (playResult?.url || '');

        if (!resolvedUrl || typeof resolvedUrl !== 'string') {
          report.issues.push(`@lazyRule 求值未返回有效直链字符串 (返回: ${JSON.stringify(playResult)})`);
        } else if (resolvedUrl === pageUrl) {
          report.issues.push(`@lazyRule 保底返回了原播放页地址，未成功嗅探或提取出真实视频流`);
          report.suggestions.push(`【AI自愈线索】@lazyRule 提取直链失败。建议检查播放页 HTML 中的 "player_aaaa"、"playData" 变量或特定视频解析接口`);
        } else {
          report.stages.lazy.success = true;
          report.stages.lazy.playUrl = resolvedUrl;
          report.stages.lazy.isDirectStream = (resolvedUrl.includes('.m3u8') || resolvedUrl.includes('.mp4') || resolvedUrl.includes('.flv'));
        }
      }
    } catch (lazyErr) {
      report.issues.push(`@lazyRule 执行求值抛错: ${lazyErr.message}`);
    }
  }

  // ================= 综合星级评分计算 (1 ~ 5 星) =================
  let score = 0;
  if (rule.title && rule.url && report.issues.length === 0) score += 1; // 1星: 元数据与基础规范
  if (report.stages.find?.success && report.stages.find?.count > 0) score += 1; // 2星: 一级列表
  if (report.stages.search?.success && report.stages.search?.count > 0) score += 1; // 3星: 搜索链路
  if (report.stages.detail?.success && report.stages.detail?.hasSeriesTitleCard && report.stages.detail?.episodesCount > 0) score += 1; // 4星: 详情与选集
  if (report.stages.lazy?.success && report.stages.lazy?.playUrl) score += 1; // 5星: 播放真源

  report.qualityScore = score;

  // 格式化输出终端展示
  if (!isJson) {
    console.log(`\n================== 海阔规则全链路仿真测试 [${report.ruleTitle}] ==================`);
    
    if (report.stages.find) {
      console.log('\n--- [阶段 1] find_rule 首页与卡片流 ---');
      if (report.stages.find.success) {
        console.log(`  ✅ 成功提取 ${report.stages.find.count} 个卡片`);
        console.log(`  样本: [${report.stages.find.sample.title}] (${report.stages.find.sample.col_type}) -> ${report.stages.find.sample.url}`);
      } else {
        console.log(`  ❌ 列表解析失败`);
      }
    }

    if (report.stages.search) {
      console.log('\n--- [阶段 2] search 全局搜索链路 ---');
      if (report.stages.search.success) {
        console.log(`  ✅ 关键词 "${keyword}" 成功检索到 ${report.stages.search.count} 个结果`);
        console.log(`  样本: [${report.stages.search.sample.title}] -> ${report.stages.search.sample.url}`);
      } else {
        console.log(`  ⚠️ 搜索未能成功提取卡片`);
      }
    }

    if (report.stages.detail) {
      console.log('\n--- [阶段 3] detail_find_rule 二级详情与选集 ---');
      if (report.stages.detail.success) {
        console.log(`  ✅ 成功提取 ${report.stages.detail.totalCount} 个详情卡片`);
        console.log(`  剧名保护卡片: ${report.stages.detail.hasSeriesTitleCard ? '✅ 已注入' : '⚠️ 缺失'}`);
        console.log(`  多线路结构: ${report.stages.detail.linesCount} 条线路`);
        console.log(`  选集播放按钮: ${report.stages.detail.episodesCount} 个分集`);
      } else {
        console.log(`  ❌ 详情页解析失败`);
      }
    }

    if (report.stages.lazy) {
      console.log('\n--- [阶段 4] @lazyRule 播放直链求值解析 ---');
      if (report.stages.lazy.success) {
        console.log(`  ✅ 成功解析播放流直链！`);
        console.log(`  直链: ${report.stages.lazy.playUrl.slice(0, 100)}...`);
        console.log(`  格式: ${report.stages.lazy.isDirectStream ? '🎬 标准流媒体 (.m3u8/.mp4)' : '🔗 直链跳转'}`);
      } else {
        console.log(`  ❌ 直链提取失败`);
      }
    }

    console.log('\n--- [质量综合评级] ---');
    const stars = '⭐'.repeat(score) + '☆'.repeat(report.totalMaxScore - score);
    console.log(`星级评分: ${score}/${report.totalMaxScore} [${stars}]`);

    if (report.issues.length > 0) {
      console.log('\n【阻断缺陷】:');
      report.issues.forEach(i => console.log('  ✗ ' + i));
    }
    if (report.warnings.length > 0) {
      console.log('\n【告警项】:');
      report.warnings.forEach(w => console.log('  ⚠️ ' + w));
    }
    if (report.suggestions.length > 0) {
      console.log('\n【AI 自动自愈线索】:');
      report.suggestions.forEach(s => console.log('  💡 ' + s));
    }
    console.log('========================================================================\n');
  }

  return report;
}

// 命令行直接执行
if (require.main === module) {
  const args = process.argv.slice(2);
  const isJson = args.includes('--json');
  const targetFile = args.find(a => !a.startsWith('--'));

  let stage = 'all';
  const stageIdx = args.indexOf('--stage');
  if (stageIdx !== -1 && args[stageIdx + 1]) stage = args[stageIdx + 1];

  let keyword = '凡人';
  const kwIdx = args.indexOf('--keyword');
  if (kwIdx !== -1 && args[kwIdx + 1]) keyword = args[kwIdx + 1];

  if (!targetFile) {
    console.log('用法: node test-rule.cjs <规则文件.json> [--stage all|find|search|detail|lazy] [--keyword "搜索词"] [--json]');
    process.exit(1);
  }

  const abs = path.resolve(process.cwd(), targetFile);
  if (!fs.existsSync(abs)) {
    console.error(`文件不存在: ${abs}`);
    process.exit(1);
  }

  const rule = JSON.parse(fs.readFileSync(abs, 'utf8'));
  testRule(rule, { stage, keyword, json: isJson }).then(rep => {
    if (isJson) {
      console.log(JSON.stringify(rep, null, 2));
    }
    process.exit(rep.issues.length === 0 ? 0 : 1);
  }).catch(err => {
    console.error('测试异常崩溃:', err.message);
    process.exit(1);
  });
}

module.exports = { testRule, syncRequest, createHikerParser };
