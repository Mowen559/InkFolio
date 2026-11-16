#!/usr/bin/env node
/**
 * 海阔视界 (HikerView) 规则一站式审计、仿真与自愈套件 (Hiker Rule Unified Suite)
 *
 * 子命令:
 * 1. audit <rule.json>     - 全生命周期一键审计 (静态合规 + 动态仿真 + 5星质量评分 + AI自愈建议)
 * 2. validate <rule.json>  - 静态合规审计 (Schema、敏感域名拦截、Rhino兼容性、语法校验)
 * 3. test <rule.json>      - 动态沙箱仿真测试 (find_rule, search, detail, @lazyRule 直链提取)
 * 4. fix <rule.json>       - 安全自动修复 (自动注入双端同构垫片、修复伪 lazy 协议、标准化格式)
 *
 * 参数选项:
 *   --json                 - 输出结构化 JSON 报告 (供 AI 自动化运维消费)
 *   --keyword <词>         - 指定搜索测试关键词 (默认: "凡人")
 *   --stage <阶段>         - 测试特定阶段: all|find|search|detail|lazy
 *   --out <输出文件>       - fix 命令保存路径 (默认覆写原文件)
 *
 * 用法示例:
 *   node hiker-rule-suite.cjs audit dmghg-rule.json
 *   node hiker-rule-suite.cjs audit dmghg-rule.json --json
 *   node hiker-rule-suite.cjs validate dmghg-rule.json
 *   node hiker-rule-suite.cjs test dmghg-rule.json --stage lazy
 *   node hiker-rule-suite.cjs fix bad-rule.json --out fixed-rule.json
 */

const fs = require('fs');
const path = require('path');
const { validateRule, FORBIDDEN_DOMAINS } = require('./validate-rule.cjs');
const { testRule } = require('./test-rule.cjs');

/**
 * 自动修复安全常见缺陷
 */
function autoFixRule(ruleContent) {
  let rule = typeof ruleContent === 'string' ? JSON.parse(ruleContent) : { ...ruleContent };
  const fixedActions = [];

  // 1. 标题与版本修复
  if (rule.title) {
    const cleanTitle = rule.title.replace(/__/g, '').trim();
    if (cleanTitle !== rule.title) {
      fixedActions.push(`清理标题冗余下划线: "${rule.title}" -> "${cleanTitle}"`);
      rule.title = cleanTitle;
    }
  }
  if (typeof rule.version === 'string') {
    const vInt = parseInt(rule.version) || 1;
    fixedActions.push(`标准化版本号为整型: "${rule.version}" -> ${vInt}`);
    rule.version = vInt;
  } else if (!rule.version || rule.version < 1) {
    rule.version = 1;
    fixedActions.push('补全默认版本号: 1');
  }

  // 2. detail_find_rule 注入双端变量垫片
  if (rule.detail_find_rule) {
    let dCode = String(rule.detail_find_rule);
    const shimStr = "var currentUrl = (typeof MY_URL !== 'undefined' && MY_URL) ? MY_URL : (typeof input !== 'undefined' ? input : '');\n";
    if (dCode.includes('input') && !dCode.includes('MY_URL')) {
      if (dCode.startsWith('js:\n')) {
        dCode = 'js:\n' + shimStr + dCode.slice(4);
      } else if (dCode.startsWith('js:')) {
        dCode = 'js:\n' + shimStr + dCode.slice(3);
      } else {
        dCode = shimStr + dCode;
      }
      fixedActions.push('detail_find_rule 首行注入双端同构变量垫片 (MY_URL / input)');
      rule.detail_find_rule = dCode;
    }

    // 3. 修复伪协议 "lazy:" 为标准 "@lazyRule=.js:"
    if (dCode.includes("'lazy:'") || dCode.includes('"lazy:"')) {
      dCode = dCode.replace(/'lazy:'/g, "'@lazyRule=.js:'").replace(/"lazy:"/g, '"@lazyRule=.js:"');
      fixedActions.push('纠正伪协议 "lazy:" 为标准 "@lazyRule=.js:"');
      rule.detail_find_rule = dCode;
    }
  }

  return {
    fixedRule: rule,
    actions: fixedActions
  };
}

/**
 * 完整审计流程 (Static + Dynamic + Rating + Guidance)
 */
async function auditRule(rulePathOrObject, options = {}) {
  let rule = null;
  let rawJson = '';

  if (typeof rulePathOrObject === 'string') {
    if (rulePathOrObject.trim().startsWith('{')) {
      rawJson = rulePathOrObject;
      rule = JSON.parse(rulePathOrObject);
    } else {
      const abs = path.resolve(process.cwd(), rulePathOrObject);
      if (!fs.existsSync(abs)) throw new Error(`文件不存在: ${abs}`);
      rawJson = fs.readFileSync(abs, 'utf8');
      rule = JSON.parse(rawJson);
    }
  } else {
    rule = rulePathOrObject;
    rawJson = JSON.stringify(rule);
  }

  // 步骤 1: 静态合规审计
  const staticResult = validateRule(rule, options);

  // 步骤 2: 动态沙箱仿真测试
  const dynamicResult = await testRule(rule, { ...options, json: true });

  // 步骤 3: 汇总与生成 AI 自愈建议
  const issues = [...staticResult.issues, ...dynamicResult.issues];
  const warnings = [...staticResult.warnings, ...dynamicResult.warnings];
  const suggestions = [...staticResult.suggestions, ...dynamicResult.suggestions];

  const overallPassed = issues.length === 0 && dynamicResult.qualityScore >= 4;

  const report = {
    ruleTitle: rule.title || '未命名规则',
    overallPassed,
    healthScore: staticResult.score,
    qualityScore: dynamicResult.qualityScore,
    totalMaxScore: 5,
    staticAudit: {
      valid: staticResult.valid,
      passesCount: staticResult.passes.length,
      issuesCount: staticResult.issues.length,
      warningsCount: staticResult.warnings.length
    },
    dynamicSimulation: {
      stages: dynamicResult.stages
    },
    issues,
    warnings,
    aiSuggestions: suggestions
  };

  if (!options.json) {
    console.log('\n========================================================================');
    console.log(`🚀 DeepCloud 海阔规则全生命周期一键审计报告: [${report.ruleTitle}]`);
    console.log('========================================================================');
    console.log(`总体状态: ${overallPassed ? '✅ 生产级可用 (PASS)' : '❌ 存在缺陷 (FAIL)'}`);
    console.log(`规范健康指数: ${report.healthScore}/100`);
    console.log(`星级功能评级: ${report.qualityScore}/${report.totalMaxScore} [${'⭐'.repeat(report.qualityScore)}${'☆'.repeat(report.totalMaxScore - report.qualityScore)}]`);

    console.log('\n--- 阶段实测详情 ---');
    if (dynamicResult.stages.find) {
      console.log(`  • 首页/分类卡片: ${dynamicResult.stages.find.success ? `✅ 成功 (${dynamicResult.stages.find.count} 项)` : '❌ 失败'}`);
    }
    if (dynamicResult.stages.search) {
      console.log(`  • 关键词搜索流: ${dynamicResult.stages.search.success ? `✅ 成功 (${dynamicResult.stages.search.count} 项)` : '⚠️ 搜索无数据'}`);
    }
    if (dynamicResult.stages.detail) {
      console.log(`  • 二级详情选集: ${dynamicResult.stages.detail.success ? `✅ 成功 (${dynamicResult.stages.detail.episodesCount} 分集, ${dynamicResult.stages.detail.linesCount} 线路)` : '❌ 失败'}`);
    }
    if (dynamicResult.stages.lazy) {
      console.log(`  • 直链流媒体求值: ${dynamicResult.stages.lazy.success ? `✅ 成功 (${dynamicResult.stages.lazy.isDirectStream ? '标准流' : '直链'})` : '❌ 直链未解析'}`);
      if (dynamicResult.stages.lazy.success) {
        console.log(`    直链预览: ${dynamicResult.stages.lazy.playUrl.slice(0, 85)}...`);
      }
    }

    if (issues.length > 0) {
      console.log('\n【❌ 阻断缺陷清单】:');
      issues.forEach(i => console.log('  ✗ ' + i));
    }
    if (warnings.length > 0) {
      console.log('\n【⚠️ 优化建议清单】:');
      warnings.forEach(w => console.log('  ⚠️ ' + w));
    }
    if (suggestions.length > 0) {
      console.log('\n【💡 AI 自动修复与自愈线索】:');
      suggestions.forEach(s => console.log('  💡 ' + s));
    }
    console.log('========================================================================\n');
  }

  return report;
}

// 命令行分发入口
async function main() {
  const args = process.argv.slice(2);
  const command = args[0];

  if (!command || command === '--help' || command === '-h') {
    console.log(`
DeepCloud 海阔规则一站式审计、仿真与自愈套件 (Hiker Rule Unified Suite)

用法:
  node hiker-rule-suite.cjs <command> <rule.json> [options]

命令:
  audit <file>      全生命周期一键审计 (静态规范 + 动态沙箱仿真 + 5星评级 + AI自愈)
  validate <file>   静态合规审计 (Schema、违禁域名拦截、Rhino语法兼容性)
  test <file>       动态沙箱仿真测试 (首页、搜索、详情选集、@lazyRule直链求值)
  fix <file>        安全自动修复 (自动注入双端同构变量垫片、标准化字段格式)

选项:
  --json            输出结构化 JSON 格式 (供 Agent / 自动化流水线调用)
  --stage <stage>   指定测试阶段: all | find | search | detail | lazy (默认: all)
  --keyword <kw>    指定搜索测试关键词 (默认: 凡人)
  --out <path>      fix 命令指定修复后的输出文件路径
`);
    process.exit(0);
  }

  const isJson = args.includes('--json');
  const fileArg = args.find((a, i) => i > 0 && !a.startsWith('--'));

  if (!fileArg) {
    console.error(`错误: 请提供规则文件路径。例如: node hiker-rule-suite.cjs ${command} my-rule.json`);
    process.exit(1);
  }

  const absPath = path.resolve(process.cwd(), fileArg);
  if (!fs.existsSync(absPath)) {
    console.error(`文件不存在: ${absPath}`);
    process.exit(1);
  }

  try {
    if (command === 'validate') {
      const content = fs.readFileSync(absPath, 'utf8');
      const res = validateRule(content);
      if (isJson) console.log(JSON.stringify(res, null, 2));
      process.exit(res.valid ? 0 : 1);
    } else if (command === 'test') {
      let stage = 'all';
      const sIdx = args.indexOf('--stage');
      if (sIdx !== -1 && args[sIdx + 1]) stage = args[sIdx + 1];

      let keyword = '凡人';
      const kIdx = args.indexOf('--keyword');
      if (kIdx !== -1 && args[kIdx + 1]) keyword = args[kIdx + 1];

      const content = fs.readFileSync(absPath, 'utf8');
      const res = await testRule(content, { stage, keyword, json: isJson });
      if (isJson) console.log(JSON.stringify(res, null, 2));
      process.exit(res.issues.length === 0 ? 0 : 1);
    } else if (command === 'audit') {
      let keyword = '凡人';
      const kIdx = args.indexOf('--keyword');
      if (kIdx !== -1 && args[kIdx + 1]) keyword = args[kIdx + 1];

      const res = await auditRule(absPath, { keyword, json: isJson });
      if (isJson) console.log(JSON.stringify(res, null, 2));
      process.exit(res.overallPassed ? 0 : 1);
    } else if (command === 'fix') {
      const content = fs.readFileSync(absPath, 'utf8');
      const { fixedRule, actions } = autoFixRule(content);

      let outPath = absPath;
      const outIdx = args.indexOf('--out');
      if (outIdx !== -1 && args[outIdx + 1]) {
        outPath = path.resolve(process.cwd(), args[outIdx + 1]);
      }

      fs.writeFileSync(outPath, JSON.stringify(fixedRule, null, 2), 'utf8');
      if (isJson) {
        console.log(JSON.stringify({ success: true, outPath, actions }, null, 2));
      } else {
        console.log(`\n✅ 规则自动修复完成 -> ${outPath}`);
        if (actions.length > 0) {
          console.log('执行的修复操作:');
          actions.forEach(a => console.log('  ✓ ' + a));
        } else {
          console.log('  (规则已高度规范，未检测到需自动修复项)');
        }
        console.log('');
      }
      process.exit(0);
    } else {
      console.error(`未知命令: "${command}". 请运行 node hiker-rule-suite.cjs --help 查看说明`);
      process.exit(1);
    }
  } catch (err) {
    if (isJson) {
      console.log(JSON.stringify({ error: err.message, stack: err.stack }));
    } else {
      console.error('执行失败:', err.message);
    }
    process.exit(1);
  }
}

if (require.main === module) {
  main();
}

module.exports = {
  validateRule,
  testRule,
  auditRule,
  autoFixRule
};
