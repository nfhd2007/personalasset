/**
 * 建表语句与种子数据
 *
 * 设计要点：
 * 1. 金额存「分」（INTEGER），不存浮点
 * 2. 账户 = 钱实际所在的地方（银行卡/支付宝余额/余额宝/微信零钱/零钱通），
 *    「支付宝」「微信」只是支付通道，不建账户
 * 3. 抵扣型红包、立减券、体验金记在 discount_cents，不算收支
 * 4. 转给他人的钱走 txn(OUT) + 分类「转给他人」；内部划转走 transfer
 * 5. 不导银行流水，银行余额靠 balance_anchor 校准
 */

export const DB_NAME: string = 'personal_asset.db';
export const DB_VERSION: number = 1;

export const CREATE_TABLES: string[] = [
  `CREATE TABLE IF NOT EXISTS account (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    type TEXT NOT NULL DEFAULT 'bank',
    balance_cents INTEGER NOT NULL DEFAULT 0,
    market_value_cents INTEGER NOT NULL DEFAULT 0,
    is_liability INTEGER NOT NULL DEFAULT 0,
    include_in_net INTEGER NOT NULL DEFAULT 1,
    match_patterns TEXT NOT NULL DEFAULT '',
    sort_order INTEGER NOT NULL DEFAULT 0,
    owner_id TEXT NOT NULL DEFAULT 'me',
    inactive INTEGER NOT NULL DEFAULT 0
  )`,

  `CREATE TABLE IF NOT EXISTS category (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    parent_id INTEGER,
    kind TEXT NOT NULL DEFAULT 'expense',
    sort_order INTEGER NOT NULL DEFAULT 0
  )`,

  `CREATE TABLE IF NOT EXISTS txn (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    occurred_at INTEGER NOT NULL,
    occurred_date TEXT NOT NULL,
    direction TEXT NOT NULL,
    amount_cents INTEGER NOT NULL,
    discount_cents INTEGER NOT NULL DEFAULT 0,
    category_id INTEGER,
    account_id INTEGER,
    peer TEXT NOT NULL DEFAULT '',
    desc TEXT NOT NULL DEFAULT '',
    source TEXT NOT NULL,
    order_no TEXT NOT NULL DEFAULT '',
    merchant_no TEXT NOT NULL DEFAULT '',
    status_raw TEXT NOT NULL DEFAULT '',
    dedup_key TEXT NOT NULL UNIQUE,
    note TEXT NOT NULL DEFAULT '',
    is_transfer INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL
  )`,

  `CREATE INDEX IF NOT EXISTS idx_txn_date ON txn(occurred_date)`,
  `CREATE INDEX IF NOT EXISTS idx_txn_cat ON txn(category_id)`,
  `CREATE INDEX IF NOT EXISTS idx_txn_account ON txn(account_id)`,

  // 极速记账用过哪些截图：同一张截图不会被认第二次
  `CREATE TABLE IF NOT EXISTS shot_used (
    key TEXT PRIMARY KEY,
    used_at INTEGER NOT NULL,
    txn_id INTEGER NOT NULL DEFAULT 0
  )`,

  `CREATE TABLE IF NOT EXISTS transfer (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    occurred_at INTEGER NOT NULL,
    from_account_id INTEGER,
    to_account_id INTEGER,
    amount_cents INTEGER NOT NULL,
    fee_cents INTEGER NOT NULL DEFAULT 0,
    kind TEXT NOT NULL DEFAULT 'internal',
    peer TEXT NOT NULL DEFAULT '',
    note TEXT NOT NULL DEFAULT '',
    dedup_key TEXT NOT NULL UNIQUE
  )`,

  `CREATE TABLE IF NOT EXISTS snapshot (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    period TEXT NOT NULL,
    account_id INTEGER NOT NULL,
    balance_cents INTEGER NOT NULL DEFAULT 0,
    market_value_cents INTEGER NOT NULL DEFAULT 0,
    taken_at INTEGER NOT NULL
  )`,

  `CREATE TABLE IF NOT EXISTS balance_anchor (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    account_id INTEGER NOT NULL,
    anchor_at INTEGER NOT NULL,
    balance_cents INTEGER NOT NULL,
    note TEXT NOT NULL DEFAULT ''
  )`,

  `CREATE TABLE IF NOT EXISTS rule (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    pattern TEXT NOT NULL,
    field TEXT NOT NULL DEFAULT 'both',
    category_id INTEGER NOT NULL,
    priority INTEGER NOT NULL DEFAULT 0
  )`,

  `CREATE TABLE IF NOT EXISTS budget (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    category_id INTEGER NOT NULL,
    period TEXT NOT NULL DEFAULT '*',
    limit_cents INTEGER NOT NULL,
    alert_ratio INTEGER NOT NULL DEFAULT 80
  )`,

  `CREATE TABLE IF NOT EXISTS pref (
    key TEXT PRIMARY KEY,
    val TEXT NOT NULL DEFAULT ''
  )`,

  `CREATE TABLE IF NOT EXISTS account_type (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    code TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL,
    color TEXT NOT NULL DEFAULT '#8C8C8C',
    is_liability INTEGER NOT NULL DEFAULT 0,
    include_in_net_default INTEGER NOT NULL DEFAULT 1,
    is_builtin INTEGER NOT NULL DEFAULT 0,
    sort_order INTEGER NOT NULL DEFAULT 0
  )`,

  // 自动记账的「识别规则」：用户自己加的额外规则，命中的文字决定归到哪个分类，或直接不认
  `CREATE TABLE IF NOT EXISTS auto_rule (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL DEFAULT '',
    kind TEXT NOT NULL DEFAULT 'category',
    pattern TEXT NOT NULL,
    target_id INTEGER NOT NULL DEFAULT 0,
    enabled INTEGER NOT NULL DEFAULT 1,
    sort_order INTEGER NOT NULL DEFAULT 0
  )`,

  // 周期账单：房租、话费、订阅这类每月固定的一笔，到日子由用户确认后生成流水
  `CREATE TABLE IF NOT EXISTS recurring (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    direction TEXT NOT NULL DEFAULT 'OUT',
    amount_cents INTEGER NOT NULL,
    category_id INTEGER NOT NULL DEFAULT 0,
    account_id INTEGER NOT NULL DEFAULT 0,
    day_of_month INTEGER NOT NULL DEFAULT 1,
    note TEXT NOT NULL DEFAULT '',
    enabled INTEGER NOT NULL DEFAULT 1,
    last_period TEXT NOT NULL DEFAULT '',
    sort_order INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL DEFAULT 0
  )`
];

/**
 * 账户类型预设：内置的 6 个老类型保持不变，另外补了存款 / 证券 / 负债几类常用的。
 * 全部幂等插入，老库启动时自动补齐，不会覆盖用户已经改过的名字或颜色。
 */
export const SEED_ACCOUNT_TYPES: string[] = [
  `INSERT INTO account_type(code,name,color,is_liability,include_in_net_default,is_builtin,sort_order)
   SELECT 'bank','银行卡','#2563EB',0,1,1,10 WHERE NOT EXISTS(SELECT 1 FROM account_type WHERE code='bank')`,
  `INSERT INTO account_type(code,name,color,is_liability,include_in_net_default,is_builtin,sort_order)
   SELECT 'ewallet','电子钱包','#12A150',0,1,1,20 WHERE NOT EXISTS(SELECT 1 FROM account_type WHERE code='ewallet')`,
  `INSERT INTO account_type(code,name,color,is_liability,include_in_net_default,is_builtin,sort_order)
   SELECT 'investment','投资理财','#E5A100',0,1,1,30 WHERE NOT EXISTS(SELECT 1 FROM account_type WHERE code='investment')`,
  `INSERT INTO account_type(code,name,color,is_liability,include_in_net_default,is_builtin,sort_order)
   SELECT 'cash','现金','#6B7280',0,1,1,40 WHERE NOT EXISTS(SELECT 1 FROM account_type WHERE code='cash')`,
  `INSERT INTO account_type(code,name,color,is_liability,include_in_net_default,is_builtin,sort_order)
   SELECT 'deposit','定期存款','#7C3AED',0,1,1,50 WHERE NOT EXISTS(SELECT 1 FROM account_type WHERE code='deposit')`,
  `INSERT INTO account_type(code,name,color,is_liability,include_in_net_default,is_builtin,sort_order)
   SELECT 'current','活期存款','#0EA5E9',0,1,1,60 WHERE NOT EXISTS(SELECT 1 FROM account_type WHERE code='current')`,
  `INSERT INTO account_type(code,name,color,is_liability,include_in_net_default,is_builtin,sort_order)
   SELECT 'fund','基金','#F59E0B',0,1,1,70 WHERE NOT EXISTS(SELECT 1 FROM account_type WHERE code='fund')`,
  `INSERT INTO account_type(code,name,color,is_liability,include_in_net_default,is_builtin,sort_order)
   SELECT 'stock','股票','#B45309',0,1,1,80 WHERE NOT EXISTS(SELECT 1 FROM account_type WHERE code='stock')`,
  `INSERT INTO account_type(code,name,color,is_liability,include_in_net_default,is_builtin,sort_order)
   SELECT 'gold','黄金','#CA8A04',0,1,1,90 WHERE NOT EXISTS(SELECT 1 FROM account_type WHERE code='gold')`,
  `INSERT INTO account_type(code,name,color,is_liability,include_in_net_default,is_builtin,sort_order)
   SELECT 'provident','公积金','#059669',0,1,1,100 WHERE NOT EXISTS(SELECT 1 FROM account_type WHERE code='provident')`,
  `INSERT INTO account_type(code,name,color,is_liability,include_in_net_default,is_builtin,sort_order)
   SELECT 'credit','信用卡','#E5484D',1,1,1,110 WHERE NOT EXISTS(SELECT 1 FROM account_type WHERE code='credit')`,
  `INSERT INTO account_type(code,name,color,is_liability,include_in_net_default,is_builtin,sort_order)
   SELECT 'loan','贷款','#B91C1C',1,1,1,120 WHERE NOT EXISTS(SELECT 1 FROM account_type WHERE code='loan')`,
  `INSERT INTO account_type(code,name,color,is_liability,include_in_net_default,is_builtin,sort_order)
   SELECT 'huabei','花呗','#E11D48',1,1,1,130 WHERE NOT EXISTS(SELECT 1 FROM account_type WHERE code='huabei')`,
  `INSERT INTO account_type(code,name,color,is_liability,include_in_net_default,is_builtin,sort_order)
   SELECT 'mortgage','房贷','#991B1B',1,1,1,140 WHERE NOT EXISTS(SELECT 1 FROM account_type WHERE code='mortgage')`,
  `INSERT INTO account_type(code,name,color,is_liability,include_in_net_default,is_builtin,sort_order)
   SELECT 'carloan','车贷','#7F1D1D',1,1,1,150 WHERE NOT EXISTS(SELECT 1 FROM account_type WHERE code='carloan')`
];

/** 账户种子：只有「钱在哪」，没有「用什么付」 */
export const SEED_ACCOUNTS: string[] = [
  `INSERT INTO account(name,type,balance_cents,is_liability,include_in_net,match_patterns,sort_order)
   VALUES('工商银行储蓄卡(7133)','bank',0,0,1,'7133|工商银行储蓄卡',10)`,
  `INSERT INTO account(name,type,balance_cents,is_liability,include_in_net,match_patterns,sort_order)
   VALUES('招商银行储蓄卡(3237)','bank',0,0,1,'3237|招商银行储蓄卡',20)`,
  `INSERT INTO account(name,type,balance_cents,is_liability,include_in_net,match_patterns,sort_order)
   VALUES('支付宝余额','ewallet',0,0,1,'账户余额',30)`,
  `INSERT INTO account(name,type,balance_cents,market_value_cents,is_liability,include_in_net,match_patterns,sort_order)
   VALUES('余额宝','investment',0,0,0,1,'余额宝',40)`,
  `INSERT INTO account(name,type,balance_cents,is_liability,include_in_net,match_patterns,sort_order)
   VALUES('微信零钱','ewallet',0,0,1,'零钱',50)`,
  `INSERT INTO account(name,type,balance_cents,market_value_cents,is_liability,include_in_net,match_patterns,sort_order)
   VALUES('零钱通','investment',0,0,0,1,'零钱通',60)`
];

/** 分类种子：一级 12 个，二级只给最常用的几个 */
export const SEED_CATEGORIES: string[] = [
  `INSERT INTO category(name,parent_id,kind,sort_order) VALUES('餐饮',NULL,'expense',1)`,
  `INSERT INTO category(name,parent_id,kind,sort_order) VALUES('交通',NULL,'expense',2)`,
  `INSERT INTO category(name,parent_id,kind,sort_order) VALUES('购物',NULL,'expense',3)`,
  `INSERT INTO category(name,parent_id,kind,sort_order) VALUES('生活缴费',NULL,'expense',4)`,
  `INSERT INTO category(name,parent_id,kind,sort_order) VALUES('学习',NULL,'expense',5)`,
  `INSERT INTO category(name,parent_id,kind,sort_order) VALUES('娱乐',NULL,'expense',6)`,
  `INSERT INTO category(name,parent_id,kind,sort_order) VALUES('住房',NULL,'expense',7)`,
  `INSERT INTO category(name,parent_id,kind,sort_order) VALUES('医疗',NULL,'expense',8)`,
  `INSERT INTO category(name,parent_id,kind,sort_order) VALUES('转给他人',NULL,'expense',9)`,
  `INSERT INTO category(name,parent_id,kind,sort_order) VALUES('副业收入',NULL,'income',10)`,
  `INSERT INTO category(name,parent_id,kind,sort_order) VALUES('红包收入',NULL,'income',11)`,
  `INSERT INTO category(name,parent_id,kind,sort_order) VALUES('转账收入',NULL,'income',12)`,
  `INSERT INTO category(name,parent_id,kind,sort_order) VALUES('内部划转',NULL,'excluded',13)`,
  `INSERT INTO category(name,parent_id,kind,sort_order) VALUES('还款',NULL,'excluded',14)`,
  `INSERT INTO category(name,parent_id,kind,sort_order) VALUES('其他',NULL,'expense',15)`
];

/**
 * 预算初始参考额度：只在「从没设过预算」时灌一次，之后用户改了就不再覆盖。
 * 数值按真实账单月均量的量级给的，随便改。
 */
export const SEED_BUDGETS: string[] = [
  `INSERT INTO budget(category_id,period,limit_cents,alert_ratio) VALUES(0,'*',220000,80)`,
  `INSERT INTO budget(category_id,period,limit_cents,alert_ratio)
   SELECT id,'*',90000,80 FROM category WHERE name='餐饮'`,
  `INSERT INTO budget(category_id,period,limit_cents,alert_ratio)
   SELECT id,'*',40000,80 FROM category WHERE name='购物'`,
  `INSERT INTO budget(category_id,period,limit_cents,alert_ratio)
   SELECT id,'*',20000,80 FROM category WHERE name='娱乐'`,
  `INSERT INTO budget(category_id,period,limit_cents,alert_ratio)
   SELECT id,'*',10000,80 FROM category WHERE name='生活缴费'`,
  `INSERT INTO budget(category_id,period,limit_cents,alert_ratio)
   SELECT id,'*',10000,80 FROM category WHERE name='学习'`,
  `INSERT INTO budget(category_id,period,limit_cents,alert_ratio)
   SELECT id,'*',30000,80 FROM category WHERE name='转给他人'`
];

/**
 * 老库补分类：用 INSERT...SELECT...WHERE NOT EXISTS 保证幂等，
 * 每次启动都跑一遍，避免已装机的库里缺新分类。
 */
export const ENSURE_CATEGORIES: string[] = [
  `INSERT INTO category(name,parent_id,kind,sort_order)
   SELECT '转账收入',NULL,'income',12 WHERE NOT EXISTS(SELECT 1 FROM category WHERE name='转账收入')`,
  `INSERT INTO category(name,parent_id,kind,sort_order)
   SELECT '转账手续费',NULL,'expense',16 WHERE NOT EXISTS(SELECT 1 FROM category WHERE name='转账手续费')`
];

/**
 * 预置分类规则：全部来自真实账单里高频出现的交易对方 / 商品说明。
 * 优先级数字小的先匹配，命中即停。
 * field：peer=只看交易对方，desc=只看商品说明，both=两者都看。
 */
export const SEED_RULES: string[] = [
  // 生活缴费（洗澡水控、电表、话费）
  `INSERT INTO rule(pattern,field,category_id,priority)
   SELECT '呱呱物联|洗澡','desc',id,10 FROM category WHERE name='生活缴费'`,
  `INSERT INTO rule(pattern,field,category_id,priority)
   SELECT '电表缴费|水费|电费|物业|话费|流量|燃气','desc',id,11 FROM category WHERE name='生活缴费'`,
  // 现金红包到账优先于购物
  `INSERT INTO rule(pattern,field,category_id,priority)
   SELECT '领更多现金红包|现金红包|红包','both',id,12 FROM category WHERE name='红包收入'`,
  // 医疗
  `INSERT INTO rule(pattern,field,category_id,priority)
   SELECT '医保|长护险|税务局','both',id,14 FROM category WHERE name='医疗'`,
  `INSERT INTO rule(pattern,field,category_id,priority)
   SELECT '药店|医院|挂号|诊所|卫生院','both',id,16 FROM category WHERE name='医疗'`,
  // 娱乐（游戏点券、会员）
  `INSERT INTO rule(pattern,field,category_id,priority)
   SELECT '王者荣耀|点券|腾讯天游|天游|游戏充值|三角洲行动','both',id,18 FROM category WHERE name='娱乐'`,
  // 餐饮
  `INSERT INTO rule(pattern,field,category_id,priority)
   SELECT '海南大学','peer',id,20 FROM category WHERE name='餐饮'`,
  `INSERT INTO rule(pattern,field,category_id,priority)
   SELECT '美食|餐厅|食堂|麻辣烫|奶茶|咖啡|烧烤|快餐|面馆|米饭','both',id,22 FROM category WHERE name='餐饮'`,
  // 学习
  `INSERT INTO rule(pattern,field,category_id,priority)
   SELECT '打印|复印|骏语','both',id,30 FROM category WHERE name='学习'`,
  `INSERT INTO rule(pattern,field,category_id,priority)
   SELECT '教育部|考试院|书店|课程|学费|培训','both',id,32 FROM category WHERE name='学习'`,
  // 交通
  `INSERT INTO rule(pattern,field,category_id,priority)
   SELECT '哈啰单车|地铁|公交|打车|滴滴|高德打车|加油','both',id,40 FROM category WHERE name='交通'`,
  // 购物
  `INSERT INTO rule(pattern,field,category_id,priority)
   SELECT '超市|便利店|百货|微信小店','both',id,50 FROM category WHERE name='购物'`,
  `INSERT INTO rule(pattern,field,category_id,priority)
   SELECT '拼多多|淘宝|京东|天猫','both',id,52 FROM category WHERE name='购物'`,
  // 娱乐（会员、影音）
  `INSERT INTO rule(pattern,field,category_id,priority)
   SELECT '会员|音乐|视频|三角币|单位代币|爱奇艺|腾讯视频|哔哩','both',id,60 FROM category WHERE name='娱乐'`,
  // 副业
  `INSERT INTO rule(pattern,field,category_id,priority)
   SELECT '三角洲|结算提现','desc',id,70 FROM category WHERE name='副业收入'`,
  // 住房
  `INSERT INTO rule(pattern,field,category_id,priority)
   SELECT '房租|住宿|宾馆|酒店','both',id,80 FROM category WHERE name='住房'`
];
