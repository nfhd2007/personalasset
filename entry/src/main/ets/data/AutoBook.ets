/**
 * 自动记账：识别引擎
 *
 * 两套引擎：
 * 1. 本地规则 —— 正则抽金额/方向/时间，关键词定商户，账户按 match_patterns 命中，
 *    分类依次走「用户识别规则 → 同商户历史 → 内置分类规则」，全程不联网。
 * 2. 云端模型 —— 把页面文字发给用户自己配置的 OpenAI 兼容接口，让模型吐 JSON。
 *
 * 鸿蒙不给三方应用读屏权限，所以「识别」这一步的输入只有三种：
 * 别的应用分享过来的文字/截图、剪贴板里的文字、自己选的截图（本地 OCR）。
 */
import { http } from '@kit.NetworkKit';
import { DBManager } from './DBManager';
import { AccountRow, AutoRuleRow, CategoryRow, Direction, ParsedBill } from './Models';

export const PREF_AUTO_ENABLED: string = 'autobook_enabled';
export const PREF_AUTO_ENGINE: string = 'autobook_engine';
export const PREF_AUTO_URL: string = 'autobook_cloud_url';
export const PREF_AUTO_KEY: string = 'autobook_cloud_key';
export const PREF_AUTO_MODEL: string = 'autobook_cloud_model';

export interface AutoConfig {
  enabled: boolean;
  engine: string;      // local | cloud
  cloudUrl: string;
  cloudKey: string;
  cloudModel: string;
}

interface RuleRowLite {
  pattern: string;
  field: string;
  categoryId: number;
  priority: number;
}

interface CloudMessage {
  role: string;
  content: string;
}

interface CloudChoice {
  message: CloudMessage;
}

interface CloudResponse {
  choices: CloudChoice[];
}

interface CloudAnswer {
  amount: string;
  direction: string;
  merchant: string;
  date: string;
  category: string;
}

interface ChatMessage {
  role: string;
  content: string;
}

interface ChatBody {
  model: string;
  messages: ChatMessage[];
  temperature: number;
}

/** 「优惠 / 立减 / 红包 / 余额」这类行里的数字不是账单金额 */
const SKIP_LINE_WORDS: string[] = ['优惠', '立减', '红包', '抵扣', '余额', '额度', '可用', '积分', '券'];

/** 常见按钮 / 标题词，不能拿来当商户名 */
const NOISE_WORDS: string[] = ['完成', '返回', '账单详情', '全部账单', '交易成功', '支付成功',
  '确定', '取消', '详情', '查看', '更多', '服务', '账单', '我的', '首页', '消息', '我',
  '收款成功', '收款到账', '付款成功', '订单', '商品', '淘宝', '京东', '拼多多', '美团', '滴滴',
  '微信支付', '微信', '支付宝', '付款方'];

const IN_WORDS: string[] = ['收款', '收入', '到账', '入账', '已收款', '退款', '已退款', '收到',
  '收钱', '转入', '进账', '红包', '返现', '报销', '工资', '提现到账', '零钱到账'];
const OUT_WORDS: string[] = ['支付', '付款', '消费', '扣款', '支出', '实付', '已支付', '转出', '付款成功'];

/** 字段标签行：其中的「付款/收款」是字段名，不是方向动作，打分前整行剔除 */
const DIRECTION_TAG_LINE: RegExp = /(付款商家|收款商家|收款方式|付款方式|收款方|付款方|付款单号|收款单号|付款备注|收款备注|付款时间|收款时间|转账时间|交易时间|交易对方|商户|对方|备注|单号)/;

export class AutoBook {
  // ==== 设置 ====

  static async loadConfig(): Promise<AutoConfig> {
    const cfg: AutoConfig = {
      enabled: (await DBManager.getPref(PREF_AUTO_ENABLED)) !== '0',
      engine: await DBManager.getPref(PREF_AUTO_ENGINE),
      cloudUrl: await DBManager.getPref(PREF_AUTO_URL),
      cloudKey: await DBManager.getPref(PREF_AUTO_KEY),
      cloudModel: await DBManager.getPref(PREF_AUTO_MODEL)
    };
    if (cfg.engine !== 'cloud') {
      cfg.engine = 'local';
    }
    return cfg;
  }

  static async saveEnabled(on: boolean): Promise<void> {
    await DBManager.setPref(PREF_AUTO_ENABLED, on ? '1' : '0');
  }

  static async saveEngine(engine: string): Promise<void> {
    await DBManager.setPref(PREF_AUTO_ENGINE, engine === 'cloud' ? 'cloud' : 'local');
  }

  static async saveCloud(url: string, key: string, model: string): Promise<void> {
    await DBManager.setPref(PREF_AUTO_URL, url.trim());
    await DBManager.setPref(PREF_AUTO_KEY, key.trim());
    await DBManager.setPref(PREF_AUTO_MODEL, model.trim());
  }

  static async ruleCount(): Promise<number> {
    return (await DBManager.listAutoRules()).length;
  }

  // ==== 识别入口 ====

  /** 探一下这段文字像不像账单，不像就返回 null */
  static async parse(text: string): Promise<ParsedBill | null> {
    const cfg = await AutoBook.loadConfig();
    const clean = AutoBook.normalize(text);
    if (clean.trim() === '') {
      return null;
    }
    if (cfg.engine === 'cloud' && cfg.cloudUrl !== '' && cfg.cloudKey !== '') {
      const cloud = await AutoBook.parseCloud(clean, cfg);
      if (cloud !== null) {
        return cloud;
      }
    }
    return await AutoBook.parseLocal(clean);
  }

  static normalize(text: string): string {
    return text.replace(/\u00a0/g, ' ')
      .replace(/￥/g, '¥')
      .replace(/\r/g, '')
      .trim();
  }

  // ==== 本地规则 ====

  static async parseLocal(text: string): Promise<ParsedBill | null> {
    const rules: AutoRuleRow[] = await DBManager.listAutoRules();
    // 用户配了「忽略」规则，命中就不认
    for (let i = 0; i < rules.length; i++) {
      const r = rules[i];
      if (r.enabled === 0 || r.kind !== 'ignore') {
        continue;
      }
      if (AutoBook.hit(r.pattern, text)) {
        return null;
      }
    }

    const amount = AutoBook.findAmount(text);
    if (amount <= 0) {
      return null;
    }
    const direction = AutoBook.findDirection(text);
    const peer = AutoBook.findPeer(text);
    const at = AutoBook.findTime(text);

    const accounts: AccountRow[] = await DBManager.listAccounts();
    const accountId = AutoBook.matchAccount(accounts, text);
    const categoryId = await AutoBook.matchCategory(text, peer, direction, rules);

    const bill: ParsedBill = {
      direction: direction,
      amountCents: amount,
      peer: peer,
      categoryId: categoryId,
      accountId: accountId,
      occurredAt: at,
      engine: '本地规则',
      hints: AutoBook.hintsOf(accountId, categoryId, accounts),
      raw: text
    };
    return bill;
  }

  private static hintsOf(accountId: number, categoryId: number, accounts: AccountRow[]): string {
    let accName = '未匹配账户';
    for (let i = 0; i < accounts.length; i++) {
      if (accounts[i].id === accountId) {
        accName = accounts[i].name;
        break;
      }
    }
    const catText = categoryId > 0 ? '已推荐分类' : '分类待补';
    return `本地规则：${accName} · ${catText}`;
  }

  /** 正则里 | 分隔的多关键词，任一命中即算 */
  static hit(pattern: string, text: string): boolean {
    const parts = pattern.split('|');
    for (let i = 0; i < parts.length; i++) {
      const p = parts[i].trim();
      if (p !== '' && text.indexOf(p) >= 0) {
        return true;
      }
    }
    return false;
  }

  private static isSkipLine(line: string): boolean {
    for (let i = 0; i < SKIP_LINE_WORDS.length; i++) {
      if (line.indexOf(SKIP_LINE_WORDS[i]) >= 0) {
        return true;
      }
    }
    return false;
  }

  /** 抽金额（分）。优先「实付/支付金额」这种明确标签，其次第一个 ¥，再其次「X元」 */
  static findAmount(text: string): number {
    const lines = text.split('\n');
    // 1) 明确标签所在行
    for (let i = 0; i < lines.length; i++) {
      const l = lines[i];
      if (l.indexOf('实付') < 0 && l.indexOf('支付金额') < 0 && l.indexOf('付款金额') < 0
        && l.indexOf('交易金额') < 0 && l.indexOf('合计') < 0) {
        continue;
      }
      const v = AutoBook.amountInLine(l);
      if (v > 0) {
        return v;
      }
    }
    // 2) 第一个 ¥ 金额（跳过优惠/余额行）
    for (let i = 0; i < lines.length; i++) {
      const l = lines[i];
      if (AutoBook.isSkipLine(l)) {
        continue;
      }
      const m = l.match(/¥\s*-?\s*([0-9]+(?:\.[0-9]{1,2})?)/);
      if (m !== null) {
        const v = Math.round(Number.parseFloat(m[1]) * 100);
        if (v > 0) {
          return v;
        }
      }
    }
    // 3) 「12.34元」
    for (let i = 0; i < lines.length; i++) {
      const l = lines[i];
      if (AutoBook.isSkipLine(l)) {
        continue;
      }
      const m = l.match(/([0-9]+(?:\.[0-9]{1,2})?)\s*元/);
      if (m !== null) {
        const v = Math.round(Number.parseFloat(m[1]) * 100);
        if (v > 0) {
          return v;
        }
      }
    }
    // 4) 页面里有「支付/收款」字样时，退一步找最像金额的浮点（必须带小数，避免把年份/时间当金额）
    if (text.indexOf('支付') >= 0 || text.indexOf('收款') >= 0) {
      const m = text.match(/[¥]?\s*-?\s*([0-9]{1,6}\.[0-9]{1,2})/);
      if (m !== null) {
        const v = Math.round(Number.parseFloat(m[1]) * 100);
        if (v > 0) {
          return v;
        }
      }
    }
    return -1;
  }

  private static amountInLine(line: string): number {
    const m1 = line.match(/¥\s*-?\s*([0-9]+(?:\.[0-9]{1,2})?)/);
    if (m1 !== null) {
      return Math.round(Number.parseFloat(m1[1]) * 100);
    }
    const m2 = line.match(/([0-9]+(?:\.[0-9]{1,2})?)\s*元/);
    if (m2 !== null) {
      return Math.round(Number.parseFloat(m2[1]) * 100);
    }
    return -1;
  }

  /** 方向：先看金额正负号（+/-，不要求紧贴 ¥），再在剔除字段标签行后的文本里按动作词打分；判不出默认支出 */
  static findDirection(text: string): string {
    // 1) 金额自带正负号是最强信号：+ 前缀 → 收入，- / − 前缀 → 支出（兼容 ¥+1.00、+1.00、-1.00 元）
    if (/¥\s*[+]|[+]\s*(?:¥|￥)?\s*[0-9]+\.[0-9]{1,2}/.test(text)) {
      return Direction.IN;
    }
    if (/¥\s*[-−]|[-−]\s*(?:¥|￥)?\s*[0-9]+\.[0-9]{1,2}/.test(text)) {
      return Direction.OUT;
    }

    // 2) 剔除字段标签行：「付款商家 / 收款方式 / 付款单号 / 付款备注 …」里的付款收款是字段名，不算动作
    const kept = text.split('\n')
      .filter(line => !DIRECTION_TAG_LINE.test(line))
      .join('\n');

    let inScore = 0;
    let outScore = 0;
    for (let i = 0; i < IN_WORDS.length; i++) {
      if (kept.indexOf(IN_WORDS[i]) >= 0) {
        inScore++;
      }
    }
    for (let i = 0; i < OUT_WORDS.length; i++) {
      if (kept.indexOf(OUT_WORDS[i]) >= 0) {
        outScore++;
      }
    }
    return inScore > outScore ? Direction.IN : Direction.OUT;
  }

  /** 商户：标签行优先（商户类先于商品类：真商户名比商品名更像对手方），其次挑一行像名字的中文 */
  static findPeer(text: string): string {
    const merchantLabels: string[] = ['商户全称', '商户名称', '商户名', '商户', '收款方', '收款人', '付款方',
      '付款给', '交易对方', '对方', '商家', '店铺名称', '店铺'];
    const goodsLabels: string[] = ['商品名称', '商品'];
    const lines = text.split('\n');
    const byMerchant = AutoBook.peerByLabels(lines, merchantLabels);
    if (byMerchant !== '') {
      return byMerchant;
    }
    const byGoods = AutoBook.peerByLabels(lines, goodsLabels);
    if (byGoods !== '') {
      return byGoods;
    }
    // 「扫二维码付款-XX超市」
    const payMatch = text.match(/(?:扫二维码付款|二维码付款|付款给|转账给)[-—：:\s]+([^\n¥，,。]{2,24})/);
    if (payMatch !== null) {
      const v = AutoBook.cleanPeer(payMatch[1]);
      if (v !== '') {
        return v;
      }
    }
    // 金额行上下紧邻的那一行最像商户（支付页普遍是「商户名 / ¥金额」挨着）。
    // 这条要排在全局兜底之前：截图顶部的状态栏文字（时间、音乐胶囊里的歌名）会跑在最前面，
    // 之前就是歌名被当成商户填进了备注。
    const byAmount = AutoBook.peerNearAmount(lines);
    if (byAmount !== '') {
      return byAmount;
    }
    // 兜底：找一行像商户名的中文
    for (let i = 0; i < lines.length; i++) {
      const l = lines[i].trim();
      if (!AutoBook.looksLikePeer(l)) {
        continue;
      }
      // 兜底挑的行也得过一遍清理，别把「微信支付」这种标题当商户
      const cleaned = AutoBook.cleanPeer(l);
      if (cleaned !== '') {
        return cleaned;
      }
    }
    return '';
  }

  /** 找金额行的邻居，按「紧邻优先」的顺序试：上 1、下 1、上 2、下 2 */
  private static peerNearAmount(lines: string[]): string {
    let amountIdx = -1;
    for (let i = 0; i < lines.length; i++) {
      const l = lines[i].trim();
      // 「¥12.00」或「-6.20」「12.00」这种独立的金额行；光秃秃整数（如状态栏电量 48）不算
      if (l.indexOf('¥') >= 0 || l.indexOf('￥') >= 0 || /^[-+]?[0-9]+(\.[0-9]{1,2})$/.test(l)) {
        amountIdx = i;
        break;
      }
    }
    if (amountIdx < 0) {
      return '';
    }
    const offsets: number[] = [-1, 1, -2, 2];
    for (let k = 0; k < offsets.length; k++) {
      const i = amountIdx + offsets[k];
      if (i < 0 || i >= lines.length) {
        continue;
      }
      const l = lines[i].trim();
      if (!AutoBook.looksLikePeer(l)) {
        continue;
      }
      const cleaned = AutoBook.cleanPeer(l);
      if (cleaned !== '') {
        return cleaned;
      }
    }
    return '';
  }

  /** 一行够不够格当商户名：长度、非金额、非字段标签、非按钮、非纯数字、含中文 */
  private static looksLikePeer(l: string): boolean {
    if (l.length < 2 || l.length > 24) {
      return false;
    }
    if (l.indexOf('¥') >= 0 || l.indexOf('￥') >= 0) {
      return false;
    }
    if (l.indexOf('付款方式') >= 0 || l.indexOf('支付方式') >= 0 || l.indexOf('状态') >= 0
      || l.indexOf('单号') >= 0) {
      return false;
    }
    // 「凭证 / 截图 / 页面」这类是标题，「摇一摇 / 领取 / 去查看」是营销位，都不是商户
    if (l.indexOf('凭证') >= 0 || l.indexOf('截图') >= 0 || l.indexOf('页面') >= 0
      || l.indexOf('摇一摇') >= 0 || l.indexOf('领取') >= 0 || l.indexOf('去查看') >= 0) {
      return false;
    }
    if (AutoBook.isLabelOnly(l)) {
      return false;
    }
    if (AutoBook.isSkipLine(l) || l.match(/^[0-9:：\-./年月日]+$/) !== null) {
      return false;
    }
    if (!/[\u4e00-\u9fa5]/.test(l)) {
      return false;
    }
    for (let k = 0; k < NOISE_WORDS.length; k++) {
      if (l === NOISE_WORDS[k]) {
        return false;
      }
    }
    return true;
  }

  /** 这一行是不是只有字段名（「收款方：」「金额」单独占一行时不是商户） */
  private static isLabelOnly(l: string): boolean {
    const t = l.replace(/[：:\s]+$/, '').replace(/[\s：:]+/g, '');
    const labels: string[] = ['商户全称', '商户名称', '商户名', '商户', '收款方', '收款人', '付款方', '付款给',
      '交易对方', '对方', '商家', '店铺名称', '店铺', '商品名称', '商品', '金额', '付款金额', '支付金额',
      '交易金额', '合计', '实付', '收款方全称', '付款时间', '交易时间', '订单号', '交易订单号', '商家订单号',
      '备注', '收支', '收付款方式', '交易状态', '交易分类'];
    for (let i = 0; i < labels.length; i++) {
      if (t === labels[i]) {
        return true;
      }
    }
    return false;
  }

  /** 按标签扫一遍：标签后必须紧跟冒号/空格，否则「付款方」会误吃「付款方式：零钱」 */
  private static peerByLabels(lines: string[], labels: string[]): string {
    for (let i = 0; i < lines.length; i++) {
      const l = lines[i].trim();
      for (let j = 0; j < labels.length; j++) {
        const label = labels[j];
        const idx = l.indexOf(label);
        if (idx < 0) {
          continue;
        }
        const after = l.substring(idx + label.length);
        if (after !== '') {
          const c = after.charAt(0);
          if (c !== '：' && c !== ':' && c !== ' ' && c !== '\t') {
            continue;
          }
        }
        let rest = after.replace(/^[：:\s]+/, '').trim();
        rest = AutoBook.cleanPeer(rest);
        if (rest !== '') {
          return rest;
        }
      }
    }
    return '';
  }

  private static cleanPeer(s: string): string {
    let v = s.replace(/[（(].*?[)）]/g, '').trim();
    v = v.replace(/^(微信支付|支付宝|支付宝支付|付款|收款)[-—：:\s]*/, '').trim();
    const noise: string[] = ['微信支付', '支付宝', '付款成功', '支付成功', '交易成功', '账单详情',
      '收款成功', '收款到账', '淘宝', '京东', '拼多多', '美团', '滴滴', '订单', '商品', '付款方'];
    for (let i = 0; i < noise.length; i++) {
      if (v === noise[i]) {
        return '';
      }
    }
    return v.length > 24 ? v.substring(0, 24) : v;
  }

  /** 时间：抓得到就按页面上的，抓不到用当前时刻 */
  static findTime(text: string): number {
    const m = text.match(
      /([0-9]{4})[-/年]([0-9]{1,2})[-/月]([0-9]{1,2})日?\s*([0-9]{1,2})?:?([0-9]{2})?:?([0-9]{2})?/);
    if (m !== null) {
      const y = Number.parseInt(m[1]);
      const mo = Number.parseInt(m[2]);
      const d = Number.parseInt(m[3]);
      const h = m[4] !== undefined ? Number.parseInt(m[4]) : 0;
      const mi = m[5] !== undefined ? Number.parseInt(m[5]) : 0;
      const se = m[6] !== undefined ? Number.parseInt(m[6]) : 0;
      if (y > 2000 && mo >= 1 && mo <= 12 && d >= 1 && d <= 31 && h <= 23 && mi <= 59) {
        return new Date(y, mo - 1, d, h, mi, se).getTime();
      }
    }
    return Date.now();
  }

  /** 账户：match_patterns 命中最长的，没命中按「支付宝/微信」兜底 */
  static matchAccount(accounts: AccountRow[], text: string): number {
    let bestId = 0;
    let bestLen = 0;
    for (let i = 0; i < accounts.length; i++) {
      const pats = accounts[i].matchPatterns.split('|');
      for (let j = 0; j < pats.length; j++) {
        const p = pats[j].trim();
        if (p !== '' && text.indexOf(p) >= 0 && p.length > bestLen) {
          bestLen = p.length;
          bestId = accounts[i].id;
        }
      }
    }
    if (bestId > 0) {
      return bestId;
    }
    const fallback = text.indexOf('微信') >= 0 ? '微信零钱'
      : (text.indexOf('支付宝') >= 0 ? '支付宝余额' : '');
    if (fallback !== '') {
      for (let i = 0; i < accounts.length; i++) {
        if (accounts[i].name === fallback) {
          return accounts[i].id;
        }
      }
    }
    return 0;
  }

  /** 分类：用户规则 → 同商户历史 → 内置规则 */
  static async matchCategory(text: string, peer: string, direction: string,
    rules: AutoRuleRow[]): Promise<number> {
    for (let i = 0; i < rules.length; i++) {
      const r = rules[i];
      if (r.enabled === 0 || r.kind !== 'category') {
        continue;
      }
      if (AutoBook.hit(r.pattern, text) || (peer !== '' && AutoBook.hit(r.pattern, peer))) {
        if (r.targetId > 0) {
          return r.targetId;
        }
      }
    }
    // 同一个商户以前归过类，就沿用
    if (peer !== '') {
      const store = DBManager.getStore();
      const rs = await store.querySql(
        `SELECT category_id FROM txn WHERE peer=? AND category_id IS NOT NULL
           ORDER BY occurred_at DESC LIMIT 1`, [peer]);
      let prev = 0;
      if (rs.goToFirstRow()) {
        prev = rs.getLong(rs.getColumnIndex('category_id'));
      }
      rs.close();
      if (prev > 0) {
        return prev;
      }
    }
    // 内置分类规则
    const cats: CategoryRow[] = await DBManager.listCategories();
    const builtin = await AutoBook.loadBuiltinRules();
    for (let i = 0; i < builtin.length; i++) {
      const r = builtin[i];
      if (AutoBook.hit(r.pattern, text)) {
        return r.categoryId;
      }
    }
    // 收入但没规则命中，交给「待归类」
    if (direction === Direction.IN || cats.length > 0) {
      return 0;
    }
    return 0;
  }

  private static async loadBuiltinRules(): Promise<RuleRowLite[]> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      'SELECT pattern,field,category_id,priority FROM rule ORDER BY priority ASC');
    const list: RuleRowLite[] = [];
    while (rs.goToNextRow()) {
      const row: RuleRowLite = {
        pattern: rs.getString(rs.getColumnIndex('pattern')),
        field: rs.getString(rs.getColumnIndex('field')),
        categoryId: rs.getLong(rs.getColumnIndex('category_id')),
        priority: rs.getLong(rs.getColumnIndex('priority'))
      };
      list.push(row);
    }
    rs.close();
    return list;
  }

  // ==== 云端模型 ====

  static async parseCloud(text: string, cfg: AutoConfig): Promise<ParsedBill | null> {
    let url = cfg.cloudUrl.trim();
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      return null;
    }
    if (url.indexOf('/chat/completions') < 0) {
      url = url.replace(/\/+$/, '') + '/chat/completions';
    }
    const prompt = '你是记账助手。从下面这段手机页面文字里找出一笔账单，只输出 JSON，不要解释：\n'
      + '{"amount":"12.34","direction":"OUT 或 IN","merchant":"商户名","date":"YYYY-MM-DD HH:mm","category":"餐饮/交通/购物/生活缴费/学习/娱乐/住房/医疗/转给他人/副业收入/红包收入/其他"}\n'
      + '找不到金额就输出 {"amount":""}。页面文字：\n' + text;
    const sysMsg: ChatMessage = { role: 'system', content: '你只输出 JSON。' };
    const userMsg: ChatMessage = { role: 'user', content: prompt };
    const msgs: ChatMessage[] = [sysMsg, userMsg];
    const bodyObj: ChatBody = {
      model: cfg.cloudModel !== '' ? cfg.cloudModel : 'gpt-4o-mini',
      messages: msgs,
      temperature: 0
    };
    const body = JSON.stringify(bodyObj);
    const client = http.createHttp();
    try {
      const resp = await client.request(url, {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'application/json',
          'Authorization': `Bearer ${cfg.cloudKey.trim()}`
        },
        extraData: body,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 15000,
        readTimeout: 40000
      });
      if (resp.responseCode !== 200) {
        return null;
      }
      const raw = resp.result as string;
      const respObj: CloudResponse = JSON.parse(raw) as CloudResponse;
      if (respObj.choices === undefined || respObj.choices.length === 0) {
        return null;
      }
      let content = respObj.choices[0].message.content;
      const start = content.indexOf('{');
      const end = content.lastIndexOf('}');
      if (start < 0 || end <= start) {
        return null;
      }
      content = content.substring(start, end + 1);
      const ans: CloudAnswer = JSON.parse(content) as CloudAnswer;
      if (ans.amount === undefined || ans.amount === '') {
        return null;
      }
      const cents = Math.round(Number.parseFloat(ans.amount.replace('¥', '')) * 100);
      if (Number.isNaN(cents) || cents <= 0) {
        return null;
      }
      const cats: CategoryRow[] = await DBManager.listCategories();
      let catId = 0;
      if (ans.category !== undefined && ans.category !== '') {
        for (let i = 0; i < cats.length; i++) {
          if (cats[i].name === ans.category) {
            catId = cats[i].id;
            break;
          }
        }
      }
      const accounts: AccountRow[] = await DBManager.listAccounts();
      const bill: ParsedBill = {
        direction: ans.direction === 'IN' ? Direction.IN : Direction.OUT,
        amountCents: cents,
        peer: ans.merchant !== undefined ? ans.merchant : '',
        categoryId: catId,
        accountId: AutoBook.matchAccount(accounts, text),
        occurredAt: AutoBook.findTime(text),
        engine: '云端模型',
        hints: '云端模型识别',
        raw: text
      };
      return bill;
    } catch (err) {
      return null;
    } finally {
      client.destroy();
    }
  }
}
