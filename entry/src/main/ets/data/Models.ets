/**
 * 数据模型定义
 * 金额一律为整数「分」，时间一律为毫秒时间戳。
 */

export enum Direction {
  IN = 'IN',
  OUT = 'OUT'
}

export enum AccountType {
  CASH = 'cash',
  BANK = 'bank',
  EWALLET = 'ewallet',
  INVESTMENT = 'investment',
  CREDIT = 'credit',
  LOAN = 'loan'
}

export enum TxnSource {
  ALIPAY = 'ALIPAY',
  WECHAT = 'WECHAT',
  MANUAL = 'MANUAL',
  AUTO = 'AUTO'
}

export enum TransferKind {
  INTERNAL = 'internal',
  REPAY = 'repay'
}

export interface AccountRow {
  id: number;
  name: string;
  type: string;
  balanceCents: number;
  marketValueCents: number;
  isLiability: number;
  includeInNet: number;
  matchPatterns: string;
  sortOrder: number;
}

export interface CategoryRow {
  id: number;
  name: string;
  parentId: number | null;
  kind: string;
  sortOrder: number;
}

/** 账户管理列表用：账户 + 它名下有多少笔流水 */
export interface AccountStat {
  id: number;
  name: string;
  type: string;
  balanceCents: number;
  isLiability: number;
  includeInNet: number;
  txnCount: number;
}

/**
 * 账户类型（可在管理页增删改）：
 * code 存进 account.type，color 用于资产页分组与曲线，isLiability 决定算资产还是负债，
 * includeInNetDefault 只作为新建账户时的默认勾选。
 */
export interface AccTypeRow {
  id: number;
  code: string;
  name: string;
  color: string;
  isLiability: number;
  includeInNetDefault: number;
  isBuiltin: number;
  sortOrder: number;
}

/** 分类管理列表用：分类 + 它名下有多少笔流水 */
export interface CategoryStat {
  id: number;
  name: string;
  kind: string;
  txnCount: number;
}

export interface TxnRow {
  id: number;
  occurredAt: number;
  occurredDate: string;
  direction: string;
  amountCents: number;
  discountCents: number;
  categoryId: number | null;
  accountId: number | null;
  peer: string;
  desc: string;
  source: string;
  orderNo: string;
  merchantNo: string;
  statusRaw: string;
  note: string;
  isTransfer: number;
}

/** 列表展示用的交易视图 */
export interface TxnView {
  id: number;
  occurredAt: number;
  occurredDate: string;
  direction: string;
  amountCents: number;
  discountCents: number;
  peer: string;
  desc: string;
  note: string;
  source: string;
  categoryName: string;
  accountName: string;
}

/** 一笔待入库的交易（解析器产出的统一结构） */
export interface ParsedTxn {
  occurredAt: number;
  direction: string;
  amountCents: number;
  discountCents: number;
  peer: string;
  desc: string;
  source: string;
  orderNo: string;
  merchantNo: string;
  statusRaw: string;
  channelRaw: string;
  note: string;
  wxType: string;
}

/** 一笔内部转账（账户之间挪钱，不进收支） */
export interface TransferRow {
  id: number;
  occurredAt: number;
  fromName: string;
  toName: string;
  amountCents: number;
  feeCents: number;
  note: string;
}

/**
 * 自动记账的「识别规则」：
 * kind=category 命中 pattern 就归到 targetId 分类；kind=ignore 命中就不认这条账单。
 * pattern 支持用 | 分隔多个关键词。
 */
export interface AutoRuleRow {
  id: number;
  name: string;
  kind: string;
  pattern: string;
  targetId: number;
  enabled: number;
  sortOrder: number;
}

/** 一次识别出来的账单，字段与录入表单一一对应 */
export interface ParsedBill {
  direction: string;
  amountCents: number;
  peer: string;
  categoryId: number;
  accountId: number;
  occurredAt: number;
  engine: string;
  hints: string;
  raw: string;
}
