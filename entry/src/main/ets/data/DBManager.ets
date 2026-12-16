import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { DB_NAME, DB_VERSION, CREATE_TABLES, SEED_ACCOUNTS, SEED_CATEGORIES, ENSURE_CATEGORIES, SEED_RULES, SEED_BUDGETS, SEED_ACCOUNT_TYPES } from './Schema';
import { AccountRow, AccountStat, AccTypeRow, AutoRuleRow, CategoryRow, CategoryStat, Direction, TransferRow, TxnView } from './Models';

const DOMAIN = 0x0001;
const TAG = 'DBManager';

/**
 * 数据库管理：建表、种子数据、常用读写。
 * 单例，进程内只初始化一次。
 */
export class DBManager {
  private static store: relationalStore.RdbStore | null = null;
  private static pending: Promise<relationalStore.RdbStore> | null = null;

  static async init(context: common.Context): Promise<relationalStore.RdbStore> {
    if (DBManager.store) {
      return DBManager.store;
    }
    if (DBManager.pending) {
      return DBManager.pending;
    }
    DBManager.pending = DBManager.doInit(context);
    return DBManager.pending;
  }

  private static async doInit(context: common.Context): Promise<relationalStore.RdbStore> {
    const config: relationalStore.StoreConfig = {
      name: DB_NAME,
      securityLevel: relationalStore.SecurityLevel.S1
    };
    const store = await relationalStore.getRdbStore(context, config);
    for (let i = 0; i < CREATE_TABLES.length; i++) {
      await store.executeSql(CREATE_TABLES[i]);
    }
    await DBManager.migrate(store);
    await DBManager.seed(store);
    DBManager.store = store;
    hilog.info(DOMAIN, TAG, 'database ready, version=%{public}d', DB_VERSION);
    return store;
  }

  /** 版本迁移：v1 为首版，后续在此按 version 递增补 ALTER */
  private static async migrate(store: relationalStore.RdbStore): Promise<void> {
    const version: number = store.version;
    if (version === 0) {
      store.version = DB_VERSION;
      return;
    }
    if (version < DB_VERSION) {
      // 预留：后续版本的 ALTER TABLE 写在这里
      store.version = DB_VERSION;
    }
  }

  /** 只在空库时灌种子，避免重复插入 */
  private static async seed(store: relationalStore.RdbStore): Promise<void> {
    const accountCount = await DBManager.count(store, 'account');
    if (accountCount === 0) {
      for (let i = 0; i < SEED_ACCOUNTS.length; i++) {
        await store.executeSql(SEED_ACCOUNTS[i]);
      }
    }
    const categoryCount = await DBManager.count(store, 'category');
    if (categoryCount === 0) {
      for (let i = 0; i < SEED_CATEGORIES.length; i++) {
        await store.executeSql(SEED_CATEGORIES[i]);
      }
    }
    // 账户类型预设（幂等，老库启动时补齐新增类型）
    for (let i = 0; i < SEED_ACCOUNT_TYPES.length; i++) {
      await store.executeSql(SEED_ACCOUNT_TYPES[i]);
    }
    // 老库补新分类（幂等）
    for (let i = 0; i < ENSURE_CATEGORIES.length; i++) {
      await store.executeSql(ENSURE_CATEGORIES[i]);
    }
    // 分类排序收敛：老库里「转账收入」「内部划转」sort_order 撞成同一个值，列表顺序不稳定
    await DBManager.normalizeCategories(store);
    // 规则每次启动都刷新成代码里的最新版（规则还不可手工编辑）
    await DBManager.refreshRules(store);

    // 预算参考额度只灌一次：灌过就写一个标记，用户改了不会被覆盖
    const rs = await store.querySql('SELECT val FROM pref WHERE key=?', ['budget_seeded']);
    let seeded = '';
    if (rs.goToFirstRow()) {
      seeded = rs.getString(rs.getColumnIndex('val'));
    }
    rs.close();
    if (seeded === '') {
      const budgetCount = await DBManager.count(store, 'budget');
      if (budgetCount === 0) {
        for (let i = 0; i < SEED_BUDGETS.length; i++) {
          await store.executeSql(SEED_BUDGETS[i]);
        }
      }
      await store.executeSql('INSERT INTO pref(key,val) VALUES(?,?)', ['budget_seeded', '1']);
    }
  }

  /** 规则整表重建：代码就是唯一真相 */
  static async refreshRules(store: relationalStore.RdbStore): Promise<void> {
    await store.executeSql('DELETE FROM rule');
    for (let i = 0; i < SEED_RULES.length; i++) {
      await store.executeSql(SEED_RULES[i]);
    }
  }

  /**
   * 分类排序收敛：一级分类按 (sort_order, id) 的顺序重编成 1..n。
   * 老库里「转账收入」和「内部划转」的 sort_order 都是 12，列表顺序不稳定；
   * 已经规范就不写库，幂等。
   */
  private static async normalizeCategories(store: relationalStore.RdbStore): Promise<void> {
    const rs = await store.querySql(
      'SELECT id,sort_order FROM category WHERE parent_id IS NULL ORDER BY sort_order, id');
    const ids: number[] = [];
    const cur: number[] = [];
    while (rs.goToNextRow()) {
      ids.push(rs.getLong(rs.getColumnIndex('id')));
      cur.push(rs.getLong(rs.getColumnIndex('sort_order')));
    }
    rs.close();
    if (ids.length === 0) {
      return;
    }
    let dirty = false;
    for (let i = 0; i < ids.length; i++) {
      if (cur[i] !== i + 1) {
        dirty = true;
        break;
      }
    }
    if (!dirty) {
      return;
    }
    await store.beginTransaction();
    try {
      for (let i = 0; i < ids.length; i++) {
        await store.executeSql('UPDATE category SET sort_order=? WHERE id=?', [i + 1, ids[i]]);
      }
      await store.commit();
    } catch (err) {
      await store.rollBack();
      throw err as Error;
    }
  }

  private static async count(store: relationalStore.RdbStore, table: string): Promise<number> {
    const rs = await store.querySql(`SELECT COUNT(*) AS c FROM ${table}`);
    let value = 0;
    if (rs.goToFirstRow()) {
      value = rs.getLong(rs.getColumnIndex('c'));
    }
    rs.close();
    return value;
  }

  static getStore(): relationalStore.RdbStore {
    if (!DBManager.store) {
      throw new Error('DBManager 尚未初始化');
    }
    return DBManager.store;
  }

  /** 统一时基：时间戳一律截到秒，避免毫秒差让同一笔账比不出相等 */
  static toSecond(at: number): number {
    return Math.floor(at / 1000) * 1000;
  }

  /**
   * 跨来源判重：同方向 + 同金额 + 时间在窗口内，手动/识别/导入一起查。
   * 双方都有账户时账户必须一致；账户为空（没识别到）不至于把真重复漏掉。
   * maxId > 0 时只跟这个 id 之前的记录比，用来把「本次导入刚插进去的行」排除在外。
   * 命中返回既有的那条流水 id，没命中返回 0。
   */
  static async findDupTxn(direction: string, amountCents: number, accountId: number,
    at: number, windowMs: number, maxId: number = 0): Promise<number> {
    const store = DBManager.getStore();
    const t = DBManager.toSecond(at);
    let sql = `SELECT id,account_id FROM txn
                 WHERE direction=? AND amount_cents=? AND occurred_at BETWEEN ? AND ?`;
    const args: Array<string | number> = [direction, amountCents, t - windowMs, t + windowMs];
    if (maxId > 0) {
      sql += ' AND id <= ?';
      args.push(maxId);
    }
    sql += ' ORDER BY ABS(occurred_at-?) ASC';
    args.push(t);
    const rs = await store.querySql(sql, args);
    let hit = 0;
    while (rs.goToNextRow()) {
      const acc = rs.getLong(rs.getColumnIndex('account_id'));
      if (accountId > 0 && acc > 0 && acc !== accountId) {
        continue;
      }
      hit = rs.getLong(rs.getColumnIndex('id'));
      break;
    }
    rs.close();
    return hit;
  }

  /** 当前 txn 表最大 id，导入时用来圈定「本次新增」的边界 */
  static async maxTxnId(): Promise<number> {
    const store = DBManager.getStore();
    const rs = await store.querySql('SELECT IFNULL(MAX(id),0) AS m FROM txn');
    let m = 0;
    if (rs.goToFirstRow()) {
      m = rs.getLong(rs.getColumnIndex('m'));
    }
    rs.close();
    return m;
  }

  /**
   * 手动记一笔。
   * 一分钟内同方向同金额同账户已经记过，就当重复不再落库，返回 false。
   */
  static async addManualTxn(direction: string, amountCents: number,
    categoryId: number, accountId: number, note: string, at: number): Promise<boolean> {
    const store = DBManager.getStore();
    const atSec = DBManager.toSecond(at);
    if (await DBManager.findDupTxn(direction, amountCents, accountId, atSec, 60000) > 0) {
      return false;
    }
    const date = DBManager.formatDate(atSec);
    const dedupKey = `MANUAL:${atSec}:${amountCents}:${Math.floor(Math.random() * 100000)}`;
    await store.executeSql(
      `INSERT INTO txn(occurred_at,occurred_date,direction,amount_cents,discount_cents,
        category_id,account_id,peer,desc,source,order_no,merchant_no,status_raw,
        dedup_key,note,is_transfer,created_at)
       VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
      [atSec, date, direction, amountCents, 0, categoryId, accountId, '', '',
        'MANUAL', '', '', '', dedupKey, note, 0, Date.now()]
    );
    await DBManager.applyToBalance(accountId, direction, amountCents);
    return true;
  }

  /** 余额随流水变化（正的进，负的出） */
  private static async applyToBalance(accountId: number, direction: string, amountCents: number): Promise<void> {
    const store = DBManager.getStore();
    const signed = direction === Direction.IN ? amountCents : -amountCents;
    await store.executeSql('UPDATE account SET balance_cents = balance_cents + ? WHERE id = ?', [signed, accountId]);
  }

  /**
   * 校准账户余额：直接写入新余额，并留一条 balance_anchor 记录。
   * 用途：银行流水不导入，靠这里按月对账把余额拉回真实值。
   */
  static async setAccountBalance(accountId: number, balanceCents: number, note: string): Promise<void> {
    const store = DBManager.getStore();
    await store.executeSql('UPDATE account SET balance_cents = ? WHERE id = ?', [balanceCents, accountId]);
    await store.executeSql(
      'INSERT INTO balance_anchor(account_id,anchor_at,balance_cents,note) VALUES(?,?,?,?)',
      [accountId, Date.now(), balanceCents, note]
    );
  }

  // ==== 极速记账：截图用过的标记 ====

  /** 这张截图是不是已经认过了 */
  static async isShotUsed(key: string): Promise<boolean> {
    const store = DBManager.getStore();
    const rs = await store.querySql('SELECT 1 AS f FROM shot_used WHERE key=?', [key]);
    const hit = rs.goToFirstRow();
    rs.close();
    return hit;
  }

  /** 记下这张截图用过了（txnId 记下它记成了哪一笔，0 表示没记成） */
  static async markShotUsed(key: string, txnId: number): Promise<void> {
    const store = DBManager.getStore();
    await store.executeSql('DELETE FROM shot_used WHERE key=?', [key]);
    await store.executeSql(
      'INSERT INTO shot_used(key,used_at,txn_id) VALUES(?,?,?)', [key, Date.now(), txnId]);
  }

  /** 还没归类的笔数 */  static async pendingCount(): Promise<number> {
    const store = DBManager.getStore();
    const rs = await store.querySql('SELECT COUNT(*) AS c FROM txn WHERE category_id IS NULL');
    let n = 0;
    if (rs.goToFirstRow()) {
      n = rs.getLong(rs.getColumnIndex('c'));
    }
    rs.close();
    return n;
  }

  /**
   * 把还没归类的流水按最新规则重跑一遍，返回本次归类掉的笔数。
   * 只碰 category_id 为空的，不会覆盖你已经手工改过的分类。
   */
  static async reclassify(): Promise<number> {
    const store = DBManager.getStore();
    const before = await DBManager.pendingCount();
    const cats = await DBManager.listCategories();
    const idOf = (name: string): number => {
      for (let i = 0; i < cats.length; i++) {
        if (cats[i].name === name) {
          return cats[i].id;
        }
      }
      return 0;
    };
    const zhuanOut = idOf('转给他人');
    const zhuanIn = idOf('转账收入');

    // 1) 转出给个人 → 转给他人；转入自个人 → 转账收入
    if (zhuanOut > 0) {
      await store.executeSql(
        `UPDATE txn SET category_id = ? WHERE category_id IS NULL AND direction = 'OUT'
           AND (peer LIKE '%转账%' OR desc LIKE '%转账%')`, [zhuanOut]);
    }
    if (zhuanIn > 0) {
      await store.executeSql(
        `UPDATE txn SET category_id = ? WHERE category_id IS NULL AND direction = 'IN'
           AND (peer LIKE '%转账%' OR desc LIKE '%转账%')`, [zhuanIn]);
    }

    // 2) 关键字规则，按优先级从小到大；后面只填仍为空的，天然就是「命中即停」
    const rs = await store.querySql(
      'SELECT pattern,field,category_id FROM rule ORDER BY priority ASC');
    const pats: string[] = [];
    const fields: string[] = [];
    const catIds: number[] = [];
    while (rs.goToNextRow()) {
      pats.push(rs.getString(rs.getColumnIndex('pattern')));
      fields.push(rs.getString(rs.getColumnIndex('field')));
      catIds.push(rs.getLong(rs.getColumnIndex('category_id')));
    }
    rs.close();

    for (let i = 0; i < pats.length; i++) {
      const parts = pats[i].split('|');
      for (let j = 0; j < parts.length; j++) {
        const p = parts[j].trim();
        if (p === '') {
          continue;
        }
        const like = `%${p}%`;
        let sql = '';
        if (fields[i] === 'peer') {
          sql = `UPDATE txn SET category_id = ? WHERE category_id IS NULL AND peer LIKE ?`;
        } else if (fields[i] === 'desc') {
          sql = `UPDATE txn SET category_id = ? WHERE category_id IS NULL AND desc LIKE ?`;
        } else {
          sql = `UPDATE txn SET category_id = ?
                 WHERE category_id IS NULL AND (peer LIKE ? OR desc LIKE ?)`;
        }
        if (fields[i] === 'both') {
          await store.executeSql(sql, [catIds[i], like, like]);
        } else {
          await store.executeSql(sql, [catIds[i], like]);
        }
      }
    }

    const after = await DBManager.pendingCount();
    return before - after;
  }

  /** 待归类按「交易对方 + 收支方向」分组，方便批量归类 */
  static async pendingGroups(): Promise<PendingGroup[]> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      `SELECT IFNULL(peer,'') AS peer,direction,COUNT(*) AS c,SUM(amount_cents) AS s,
              MAX(occurred_date) AS d
       FROM txn WHERE category_id IS NULL
       GROUP BY peer,direction ORDER BY c DESC`);
    const list: PendingGroup[] = [];
    while (rs.goToNextRow()) {
      const row: PendingGroup = {
        peer: rs.getString(rs.getColumnIndex('peer')),
        direction: rs.getString(rs.getColumnIndex('direction')),
        count: rs.getLong(rs.getColumnIndex('c')),
        amountCents: rs.getLong(rs.getColumnIndex('s')),
        lastDate: rs.getString(rs.getColumnIndex('d'))
      };
      list.push(row);
    }
    rs.close();
    return list;
  }

  /** 把某个交易对方（同方向）的待归类流水一次性归类 */
  static async assignPeer(peer: string, direction: string, categoryId: number): Promise<number> {
    const store = DBManager.getStore();
    const before = await DBManager.pendingCount();
    await store.executeSql(
      `UPDATE txn SET category_id = ? WHERE category_id IS NULL AND peer = ? AND direction = ?`,
      [categoryId, peer, direction]);
    const after = await DBManager.pendingCount();
    return before - after;
  }

  /** 某月收支汇总 */
  static async monthSummary(period: string): Promise<MonthSummary> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      `SELECT
         SUM(CASE WHEN direction='IN' AND is_transfer=0 THEN amount_cents ELSE 0 END) AS income,
         SUM(CASE WHEN direction='OUT' AND is_transfer=0 THEN amount_cents ELSE 0 END) AS expense
       FROM txn WHERE substr(occurred_date,1,7)=?`, [period]);
    const summary: MonthSummary = { incomeCents: 0, expenseCents: 0 };
    if (rs.goToFirstRow()) {
      summary.incomeCents = rs.getLong(rs.getColumnIndex('income'));
      summary.expenseCents = rs.getLong(rs.getColumnIndex('expense'));
    }
    rs.close();
    return summary;
  }

  /** 净资产 = 资产 - 负债 */
  static async netWorth(): Promise<number> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      `SELECT
         SUM(CASE WHEN is_liability=0 THEN balance_cents + market_value_cents ELSE 0 END) AS assets,
         SUM(CASE WHEN is_liability=1 THEN balance_cents ELSE 0 END) AS liabilities
       FROM account WHERE inactive=0 AND include_in_net=1`);
    let net = 0;
    if (rs.goToFirstRow()) {
      net = rs.getLong(rs.getColumnIndex('assets')) - rs.getLong(rs.getColumnIndex('liabilities'));
    }
    rs.close();
    return net;
  }

  // ==== 净资产曲线 ====

  /**
   * 把今天的净资产写进 snapshot 表。
   * 每个账户一行（account_id=该账户）+ 一行总额（account_id=0），同一天重复调用就整日覆盖。
   */
  private static snapWriting: boolean = false;

  static async writeDailySnapshot(): Promise<void> {
    // 首页、曲线页、资产页可能在毫秒内先后调用；并发的事务会让「先删后插」互相踩到，
    // 导致同一天出现多组重复行。已经在写就直接跳过，反正写的是同一份当前状态。
    if (DBManager.snapWriting) {
      return;
    }
    DBManager.snapWriting = true;
    const store = DBManager.getStore();
    try {
      await DBManager.doWriteSnapshot(store);
    } finally {
      DBManager.snapWriting = false;
    }
  }

  private static async doWriteSnapshot(store: relationalStore.RdbStore): Promise<void> {
    const today = DBManager.formatDate(Date.now());
    const net = await DBManager.netWorth();
    const accounts = await DBManager.listAccounts();
    const now = Date.now();
    await store.beginTransaction();
    try {
      await store.executeSql('DELETE FROM snapshot WHERE period=?', [today]);
      for (let i = 0; i < accounts.length; i++) {
        const a = accounts[i];
        if (a.includeInNet !== 1) {
          continue;
        }
        await store.executeSql(
          'INSERT INTO snapshot(period,account_id,balance_cents,market_value_cents,taken_at) VALUES(?,?,?,?,?)',
          [today, a.id, a.balanceCents, a.marketValueCents, now]);
      }
      await store.executeSql(
        'INSERT INTO snapshot(period,account_id,balance_cents,market_value_cents,taken_at) VALUES(?,?,?,?,?)',
        [today, 0, net, 0, now]);
      await store.commit();
    } catch (err) {
      await store.rollBack();
      throw err as Error;
    }
  }

  /**
   * 净资产历史序列。
   * 有快照的日子用快照值；没有快照的日子按「今天的净资产减去之后发生的净流水」倒推，
   * 这样第一天装上也能立刻看到一段真实曲线。
   * days>0 时返回 days+1 个点：首点是区间开始前一天的收盘净值，
   * 这样「首尾涨跌」正好等于「期间收入 - 期间支出」。
   * days<=0 表示从最早有数据的日期开始。
   */
  static async netSeries(days: number): Promise<NetSeries> {
    const store = DBManager.getStore();
    const todayMs = DBManager.dayStartMs(Date.now());
    const net = await DBManager.netWorth();

    const snap: Map<string, number> = new Map();
    const rsSnap = await store.querySql('SELECT period,balance_cents FROM snapshot WHERE account_id=0 ORDER BY rowid');
    while (rsSnap.goToNextRow()) {
      snap.set(rsSnap.getString(rsSnap.getColumnIndex('period')),
        rsSnap.getLong(rsSnap.getColumnIndex('balance_cents')));
    }
    rsSnap.close();

    const delta: Map<string, number> = new Map();
    const rsDelta = await store.querySql(
      `SELECT t.occurred_date AS d,
              SUM(CASE WHEN t.direction='IN' THEN t.amount_cents ELSE -t.amount_cents END) AS v
       FROM txn t LEFT JOIN category c ON c.id=t.category_id
       WHERE t.is_transfer=0 AND IFNULL(c.kind,'')<>'excluded'
       GROUP BY t.occurred_date`);
    while (rsDelta.goToNextRow()) {
      delta.set(rsDelta.getString(rsDelta.getColumnIndex('d')), rsDelta.getLong(rsDelta.getColumnIndex('v')));
    }
    rsDelta.close();

    let offset = 0;
    if (days > 0) {
      // 多留一天作为区间起点的基点，区间本身还是 days 个整天（含今天）
      offset = days;
    } else {
      const rsMin = await store.querySql('SELECT MIN(occurred_date) AS m FROM txn');
      let earliest = '';
      if (rsMin.goToFirstRow() && !rsMin.isColumnNull(rsMin.getColumnIndex('m'))) {
        earliest = rsMin.getString(rsMin.getColumnIndex('m'));
      }
      rsMin.close();
      let snapEarliest = '';
      snap.forEach((v: number, k: string) => {
        if (snapEarliest === '' || k < snapEarliest) {
          snapEarliest = k;
        }
      });
      if (snapEarliest !== '' && (earliest === '' || snapEarliest < earliest)) {
        earliest = snapEarliest;
      }
      if (earliest !== '') {
        const diff = Math.floor((todayMs - DBManager.dateMs(earliest)) / 86400000);
        offset = diff > 0 ? diff : 0;
      }
    }
    if (offset > 3650) {
      offset = 3650;
    }

    let running = net;
    const list: NetPoint[] = [];
    for (let i = 0; i <= offset; i++) {
      const d = DBManager.formatDate(todayMs - i * 86400000);
      const s = snap.get(d);
      if (s !== undefined) {
        running = s as number;
      }
      list.push({ date: d, netCents: running, fromSnapshot: s !== undefined });
      const de = delta.get(d);
      if (de !== undefined) {
        running -= de as number;
      }
    }
    list.reverse();

    let income = 0;
    let expense = 0;
    if (list.length > 0) {
      // 只用「首日之后」的流水：首日当天的收支已经体现在起点净值里，否则会和区间涨跌对不上
      const rsSum = await store.querySql(
        `SELECT
           SUM(CASE WHEN direction='IN' AND is_transfer=0 THEN amount_cents ELSE 0 END) AS inc,
           SUM(CASE WHEN direction='OUT' AND is_transfer=0 THEN amount_cents ELSE 0 END) AS exp
         FROM txn WHERE occurred_date>?`,
        [list[0].date]);
      if (rsSum.goToFirstRow()) {
        income = rsSum.getLong(rsSum.getColumnIndex('inc'));
        expense = rsSum.getLong(rsSum.getColumnIndex('exp'));
      }
      rsSum.close();
    }

    const series: NetSeries = { points: list, incomeCents: income, expenseCents: expense };
    return series;
  }

  /**
   * 某一组账户（同一类型）的净值序列。
   * 口径与 netSeries 一样，只是把「全部账户」换成传入的账户集合：
   * 资产类算余额 + 市值，负债类只用余额并取负；有快照用快照，没有就按流水倒推。
   */
  static async groupSeries(accountIds: number[], days: number): Promise<NetSeries> {
    const empty: NetSeries = { points: [], incomeCents: 0, expenseCents: 0 };
    if (accountIds.length === 0) {
      return empty;
    }
    const store = DBManager.getStore();
    const ids = accountIds.join(',');
    const todayMs = DBManager.dayStartMs(Date.now());

    // 当前组净值（只算计入净值、未停用的账户）
    let now = 0;
    const liab: Map<number, number> = new Map();
    const rsNow = await store.querySql(
      `SELECT id,balance_cents,market_value_cents,is_liability FROM account
       WHERE id IN (${ids}) AND inactive=0`);
    while (rsNow.goToNextRow()) {
      const id = rsNow.getLong(rsNow.getColumnIndex('id'));
      const b = rsNow.getLong(rsNow.getColumnIndex('balance_cents'));
      const mv = rsNow.getLong(rsNow.getColumnIndex('market_value_cents'));
      const isL = rsNow.getLong(rsNow.getColumnIndex('is_liability'));
      liab.set(id, isL);
      now += isL === 1 ? -b : b + mv;
    }
    rsNow.close();

    // 组内每日快照合计；同一天同一账户只取最后写入的一行，
    // 防止历史并发写快照留下的重复行把数值翻倍
    const snap: Map<string, number> = new Map();
    const rsSnap = await store.querySql(
      `SELECT period,account_id,balance_cents,market_value_cents FROM snapshot s
       WHERE account_id<>0 AND account_id IN (${ids})
         AND rowid=(SELECT MAX(rowid) FROM snapshot x WHERE x.period=s.period AND x.account_id=s.account_id)`);
    while (rsSnap.goToNextRow()) {
      const p = rsSnap.getString(rsSnap.getColumnIndex('period'));
      const aid = rsSnap.getLong(rsSnap.getColumnIndex('account_id'));
      const b = rsSnap.getLong(rsSnap.getColumnIndex('balance_cents'));
      const mv = rsSnap.getLong(rsSnap.getColumnIndex('market_value_cents'));
      const isL = liab.get(aid);
      const signed = isL === 1 ? -b : b + mv;
      const old = snap.get(p);
      snap.set(p, old === undefined ? signed : old + signed);
    }
    rsSnap.close();

    // 组内每日净流水
    const delta: Map<string, number> = new Map();
    const rsDelta = await store.querySql(
      `SELECT t.occurred_date AS d,
              SUM(CASE WHEN t.direction='IN' THEN t.amount_cents ELSE -t.amount_cents END) AS v
       FROM txn t LEFT JOIN category c ON c.id=t.category_id
       WHERE t.account_id IN (${ids}) AND t.is_transfer=0 AND IFNULL(c.kind,'')<>'excluded'
       GROUP BY t.occurred_date`);
    while (rsDelta.goToNextRow()) {
      delta.set(rsDelta.getString(rsDelta.getColumnIndex('d')), rsDelta.getLong(rsDelta.getColumnIndex('v')));
    }
    rsDelta.close();

    let offset = 0;
    if (days > 0) {
      offset = days;
    } else {
      let earliest = '';
      const rsMin = await store.querySql(
        `SELECT MIN(occurred_date) AS m FROM txn WHERE account_id IN (${ids})`);
      if (rsMin.goToFirstRow() && !rsMin.isColumnNull(rsMin.getColumnIndex('m'))) {
        earliest = rsMin.getString(rsMin.getColumnIndex('m'));
      }
      rsMin.close();
      let snapEarliest = '';
      snap.forEach((v: number, k: string) => {
        if (snapEarliest === '' || k < snapEarliest) {
          snapEarliest = k;
        }
      });
      if (snapEarliest !== '' && (earliest === '' || snapEarliest < earliest)) {
        earliest = snapEarliest;
      }
      if (earliest !== '') {
        const diff = Math.floor((todayMs - DBManager.dateMs(earliest)) / 86400000);
        offset = diff > 0 ? diff : 0;
      }
    }
    if (offset > 3650) {
      offset = 3650;
    }

    let running = now;
    const list: NetPoint[] = [];
    for (let i = 0; i <= offset; i++) {
      const d = DBManager.formatDate(todayMs - i * 86400000);
      const s = snap.get(d);
      if (s !== undefined) {
        running = s as number;
      }
      list.push({ date: d, netCents: running, fromSnapshot: s !== undefined });
      const de = delta.get(d);
      if (de !== undefined) {
        running -= de as number;
      }
    }
    list.reverse();

    let income = 0;
    let expense = 0;
    if (list.length > 0) {
      const rsSum = await store.querySql(
        `SELECT
           SUM(CASE WHEN direction='IN' AND is_transfer=0 THEN amount_cents ELSE 0 END) AS inc,
           SUM(CASE WHEN direction='OUT' AND is_transfer=0 THEN amount_cents ELSE 0 END) AS exp
         FROM txn WHERE account_id IN (${ids}) AND occurred_date>?`,
        [list[0].date]);
      if (rsSum.goToFirstRow()) {
        income = rsSum.getLong(rsSum.getColumnIndex('inc'));
        expense = rsSum.getLong(rsSum.getColumnIndex('exp'));
      }
      rsSum.close();
    }

    const series: NetSeries = { points: list, incomeCents: income, expenseCents: expense };
    return series;
  }

  /** 当天 0 点的时间戳 */
  static dayStartMs(ms: number): number {
    const d = new Date(ms);
    return new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
  }

  /** YYYY-MM-DD → 当天 0 点时间戳 */
  static dateMs(date: string): number {
    const parts = date.split('-');
    if (parts.length < 3) {
      return Date.now();
    }
    return new Date(Number.parseInt(parts[0]), Number.parseInt(parts[1]) - 1, Number.parseInt(parts[2])).getTime();
  }

  /** 分类列表 */
  static async listCategories(): Promise<CategoryRow[]> {
    const store = DBManager.getStore();
    const rs = await store.querySql('SELECT id,name,parent_id,kind,sort_order FROM category ORDER BY sort_order, id');
    const list: CategoryRow[] = [];
    while (rs.goToNextRow()) {
      const row: CategoryRow = {
        id: rs.getLong(rs.getColumnIndex('id')),
        name: rs.getString(rs.getColumnIndex('name')),
        parentId: rs.isColumnNull(rs.getColumnIndex('parent_id')) ? null : rs.getLong(rs.getColumnIndex('parent_id')),
        kind: rs.getString(rs.getColumnIndex('kind')),
        sortOrder: rs.getLong(rs.getColumnIndex('sort_order'))
      };
      list.push(row);
    }
    rs.close();
    return list;
  }

  /** 账户列表 */
  static async listAccounts(): Promise<AccountRow[]> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      'SELECT id,name,type,balance_cents,market_value_cents,is_liability,include_in_net,match_patterns,sort_order FROM account WHERE inactive=0 ORDER BY sort_order, id');
    const list: AccountRow[] = [];
    while (rs.goToNextRow()) {
      const row: AccountRow = {
        id: rs.getLong(rs.getColumnIndex('id')),
        name: rs.getString(rs.getColumnIndex('name')),
        type: rs.getString(rs.getColumnIndex('type')),
        balanceCents: rs.getLong(rs.getColumnIndex('balance_cents')),
        marketValueCents: rs.getLong(rs.getColumnIndex('market_value_cents')),
        isLiability: rs.getLong(rs.getColumnIndex('is_liability')),
        includeInNet: rs.getLong(rs.getColumnIndex('include_in_net')),
        matchPatterns: rs.getString(rs.getColumnIndex('match_patterns')),
        sortOrder: rs.getLong(rs.getColumnIndex('sort_order'))
      };
      list.push(row);
    }
    rs.close();
    return list;
  }

  /** 最近流水（含分类名与账户名） */
  static async recentTxns(limit: number): Promise<TxnView[]> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      `SELECT t.id,t.occurred_at,t.occurred_date,t.direction,t.amount_cents,t.discount_cents,
              t.peer,t.desc,t.note,t.source,
              IFNULL(c.name,'待归类') AS category_name, IFNULL(a.name,'') AS account_name
       FROM txn t
       LEFT JOIN category c ON c.id = t.category_id
       LEFT JOIN account a ON a.id = t.account_id
       ORDER BY t.occurred_at DESC LIMIT ?`, [limit]);
    const list: TxnView[] = [];
    while (rs.goToNextRow()) {
      const row: TxnView = {
        id: rs.getLong(rs.getColumnIndex('id')),
        occurredAt: rs.getLong(rs.getColumnIndex('occurred_at')),
        occurredDate: rs.getString(rs.getColumnIndex('occurred_date')),
        direction: rs.getString(rs.getColumnIndex('direction')),
        amountCents: rs.getLong(rs.getColumnIndex('amount_cents')),
        discountCents: rs.getLong(rs.getColumnIndex('discount_cents')),
        peer: rs.getString(rs.getColumnIndex('peer')),
        desc: rs.getString(rs.getColumnIndex('desc')),
        note: rs.getString(rs.getColumnIndex('note')),
        source: rs.getString(rs.getColumnIndex('source')),
        categoryName: rs.getString(rs.getColumnIndex('category_name')),
        accountName: rs.getString(rs.getColumnIndex('account_name'))
      };
      list.push(row);
    }
    rs.close();
    return list;
  }

  static formatDate(ms: number): string {
    const d = new Date(ms);
    const y = d.getFullYear();
    const m = (d.getMonth() + 1).toString().padStart(2, '0');
    const day = d.getDate().toString().padStart(2, '0');
    return `${y}-${m}-${day}`;
  }

  // ==== 单条流水读取 / 编辑 / 删除 ====

  /** 读一条流水（含分类名与账户名），不存在返回 null */
  static async getTxn(id: number): Promise<TxnView | null> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      `SELECT t.id,t.occurred_at,t.occurred_date,t.direction,t.amount_cents,t.discount_cents,
              t.peer,t.desc,t.note,t.source,
              IFNULL(c.name,'待归类') AS category_name, IFNULL(a.name,'') AS account_name
       FROM txn t
       LEFT JOIN category c ON c.id = t.category_id
       LEFT JOIN account a ON a.id = t.account_id
       WHERE t.id = ?`, [id]);
    let row: TxnView | null = null;
    if (rs.goToFirstRow()) {
      row = {
        id: rs.getLong(rs.getColumnIndex('id')),
        occurredAt: rs.getLong(rs.getColumnIndex('occurred_at')),
        occurredDate: rs.getString(rs.getColumnIndex('occurred_date')),
        direction: rs.getString(rs.getColumnIndex('direction')),
        amountCents: rs.getLong(rs.getColumnIndex('amount_cents')),
        discountCents: rs.getLong(rs.getColumnIndex('discount_cents')),
        peer: rs.getString(rs.getColumnIndex('peer')),
        desc: rs.getString(rs.getColumnIndex('desc')),
        note: rs.getString(rs.getColumnIndex('note')),
        source: rs.getString(rs.getColumnIndex('source')),
        categoryName: rs.getString(rs.getColumnIndex('category_name')),
        accountName: rs.getString(rs.getColumnIndex('account_name'))
      };
    }
    rs.close();
    return row;
  }

  /**
   * 改一笔流水：日期 / 收支方向 / 金额 / 分类 / 账户 / 备注。
   * categoryId、accountId 传 0 表示清空（待归类 / 未指定）。
   * 只有手动记的流水才联动账户余额；导入的流水不动余额，余额靠校准。
   */
  static async updateTxn(id: number, dateStr: string, direction: string, amountCents: number,
    categoryId: number, accountId: number, note: string): Promise<void> {
    const store = DBManager.getStore();
    let oldAt: number = 0;
    let oldDir: string = '';
    let oldAmount: number = 0;
    let oldAcc: number = 0;
    let oldSource: string = '';
    const rs = await store.querySql(
      'SELECT occurred_at,direction,amount_cents,account_id,source FROM txn WHERE id=?', [id]);
    if (rs.goToFirstRow()) {
      oldAt = rs.getLong(rs.getColumnIndex('occurred_at'));
      oldDir = rs.getString(rs.getColumnIndex('direction'));
      oldAmount = rs.getLong(rs.getColumnIndex('amount_cents'));
      oldAcc = rs.getLong(rs.getColumnIndex('account_id'));
      oldSource = rs.getString(rs.getColumnIndex('source'));
    }
    rs.close();
    if (oldAt === 0) {
      return;
    }
    // 日期改了但保留原来的时分秒，避免同一天的多笔顺序被打乱
    const base = DBManager.dateMs(dateStr);
    const old = new Date(oldAt);
    const at = base + old.getHours() * 3600000 + old.getMinutes() * 60000 + old.getSeconds() * 1000;

    const catExpr = categoryId > 0 ? '?' : 'NULL';
    const accExpr = accountId > 0 ? '?' : 'NULL';
    const args: Array<string | number> = [at, dateStr, direction, amountCents];
    if (categoryId > 0) {
      args.push(categoryId);
    }
    if (accountId > 0) {
      args.push(accountId);
    }
    args.push(note);
    args.push(id);
    await store.executeSql(
      `UPDATE txn SET occurred_at=?,occurred_date=?,direction=?,amount_cents=?,
              category_id=${catExpr},account_id=${accExpr},note=? WHERE id=?`, args);

    if (oldSource === 'MANUAL' || oldSource === 'AUTO' || oldSource === 'RECURRING') {
      if (oldAcc > 0 && oldAmount !== 0) {
        await DBManager.applyToBalance(oldAcc, oldDir, -oldAmount);
      }
      if (accountId > 0 && amountCents !== 0) {
        await DBManager.applyToBalance(accountId, direction, amountCents);
      }
    }
  }

  /**
   * 删一笔流水，并把它当初加在余额上的那笔退回去。
   * 只有 TRANSFER_FEE 不动余额——手续费的余额在转账时已经扣过了。
   */
  static async deleteTxn(id: number): Promise<void> {
    const store = DBManager.getStore();
    let oldDir: string = '';
    let oldAmount: number = 0;
    let oldAcc: number = 0;
    let oldSource: string = '';
    const rs = await store.querySql(
      'SELECT direction,amount_cents,account_id,source FROM txn WHERE id=?', [id]);
    if (rs.goToFirstRow()) {
      oldDir = rs.getString(rs.getColumnIndex('direction'));
      oldAmount = rs.getLong(rs.getColumnIndex('amount_cents'));
      oldAcc = rs.getLong(rs.getColumnIndex('account_id'));
      oldSource = rs.getString(rs.getColumnIndex('source'));
    }
    rs.close();
    await store.executeSql('DELETE FROM txn WHERE id=?', [id]);
    if (oldSource !== 'TRANSFER_FEE' && oldAcc > 0 && oldAmount > 0) {
      await DBManager.applyToBalance(oldAcc, oldDir, -oldAmount);
    }
  }

  // ==== 查重清理：扫出历史重复，确认后合并 ====

  /** 扫描所有流水，按「同账户 + 同方向 + 同金额 + 时间贴近」找出疑似重复 */
  static async dupScan(windowMs: number = 180000): Promise<DupScan> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      `SELECT t.id,t.occurred_at,t.occurred_date,t.direction,t.amount_cents,
              IFNULL(t.account_id,0) AS acc_id,t.source,t.peer,t.note,
              IFNULL(c.name,'待归类') AS cat_name, IFNULL(a.name,'') AS acc_name
         FROM txn t
         LEFT JOIN category c ON c.id = t.category_id
         LEFT JOIN account a ON a.id = t.account_id
        WHERE t.amount_cents > 0
        ORDER BY t.account_id ASC, t.direction ASC, t.amount_cents ASC, t.occurred_at ASC`);
    const rows: DupScanRow[] = [];
    while (rs.goToNextRow()) {
      const row: DupScanRow = {
        id: rs.getLong(rs.getColumnIndex('id')),
        at: rs.getLong(rs.getColumnIndex('occurred_at')),
        date: rs.getString(rs.getColumnIndex('occurred_date')),
        direction: rs.getString(rs.getColumnIndex('direction')),
        amountCents: rs.getLong(rs.getColumnIndex('amount_cents')),
        accId: rs.getLong(rs.getColumnIndex('acc_id')),
        source: rs.getString(rs.getColumnIndex('source')),
        peer: rs.getString(rs.getColumnIndex('peer')),
        note: rs.getString(rs.getColumnIndex('note')),
        catName: rs.getString(rs.getColumnIndex('cat_name')),
        accName: rs.getString(rs.getColumnIndex('acc_name'))
      };
      rows.push(row);
    }
    rs.close();

    const groups: DupGroup[] = [];
    let i = 0;
    while (i < rows.length) {
      const head = rows[i];
      let j = i + 1;
      while (j < rows.length
        && rows[j].accId === head.accId
        && rows[j].direction === head.direction
        && rows[j].amountCents === head.amountCents
        && rows[j].date === head.date) {
        j++;
      }
      const bucket: DupScanRow[] = rows.slice(i, j);
      i = j;
      if (bucket.length < 2) {
        continue;
      }

      // 一、紧挨着的（默认 3 分钟内）：高置信，直接建议合并
      const used: boolean[] = [];
      for (let z = 0; z < bucket.length; z++) {
        used.push(false);
      }
      let k = 0;
      while (k < bucket.length) {
        let m = k + 1;
        while (m < bucket.length && bucket[m].at - bucket[m - 1].at <= windowMs) {
          m++;
        }
        if (m - k >= 2) {
          const run: DupScanRow[] = bucket.slice(k, m);
          groups.push(DBManager.buildDupGroup(run, 'strict', head));
          for (let z = k; z < m; z++) {
            used[z] = true;
          }
        }
        k = m;
      }

      // 二、同一天里来源不同的（手动/识别 与 账单）：可能重复，逐组让人确认
      const left: DupScanRow[] = [];
      for (let z = 0; z < bucket.length; z++) {
        if (!used[z]) {
          left.push(bucket[z]);
        }
      }
      if (left.length >= 2 && head.accId > 0) {
        let hasManual = false;
        let hasBill = false;
        for (let z = 0; z < left.length; z++) {
          if (DBManager.isManualLike(left[z].source)) {
            hasManual = true;
          } else if (left[z].source !== 'TRANSFER_FEE') {
            hasBill = true;
          }
        }
        if (hasManual && hasBill) {
          groups.push(DBManager.buildDupGroup(left, 'day', head));
        }
      }
    }

    groups.sort((a: DupGroup, b: DupGroup) => {
      if (a.kind !== b.kind) {
        return a.kind === 'strict' ? -1 : 1;
      }
      return b.sortAt - a.sortAt;
    });

    let strict = 0;
    let day = 0;
    for (let z = 0; z < groups.length; z++) {
      if (groups[z].kind === 'strict') {
        strict++;
      } else {
        day++;
      }
    }
    return { strict: strict, day: day, groups: groups };
  }

  private static buildDupGroup(run: DupScanRow[], kind: string, head: DupScanRow): DupGroup {
    const items: DupItem[] = [];
    let keepId = 0;
    for (let z = 0; z < run.length; z++) {
      const r = run[z];
      if (keepId === 0 && DBManager.isManualLike(r.source)) {
        keepId = r.id;
      }
      items.push({
        id: r.id,
        occurredAt: r.at,
        clock: DBManager.clockOf(r.at),
        sourceLabel: DBManager.sourceLabelOf(r.source),
        source: r.source,
        manualLike: DBManager.isManualLike(r.source),
        catName: r.catName,
        peer: r.peer !== '' ? r.peer : r.note,
        note: r.note,
        keep: false
      });
    }
    if (keepId === 0) {
      keepId = run[0].id;
    }
    for (let z = 0; z < items.length; z++) {
      items[z].keep = items[z].id === keepId;
    }
    const first = run[0].at;
    const last = run[run.length - 1].at;
    const spanMin = Math.floor((last - first) / 60000);
    const spanSec = Math.floor(((last - first) % 60000) / 1000);
    const spanText = kind === 'strict'
      ? `${DBManager.clockOf(first)} – ${DBManager.clockOf(last)}，差 ${spanMin} 分 ${spanSec} 秒`
      : `${run.length} 笔同额、来源不同`;
    return {
      key: `${head.accId}|${head.direction}|${head.amountCents}|${head.date}|${kind}|${run[0].id}`,
      kind: kind,
      amountCents: head.amountCents,
      direction: head.direction,
      accountName: head.accName !== '' ? head.accName : '未指定账户',
      dateLabel: head.date,
      spanText: spanText,
      sortAt: last,
      items: items,
      keepId: keepId
    };
  }

  /** 合并一组：留下 keepId，其余删掉并把余额退回去；单号/备注/分类顺手回填到留下的那条 */
  static async mergeDup(keepId: number, dropIds: number[]): Promise<number> {
    if (dropIds.length === 0 || keepId <= 0) {
      return 0;
    }
    const store = DBManager.getStore();
    await store.beginTransaction();
    try {
      let n = 0;
      for (let i = 0; i < dropIds.length; i++) {
        const id = dropIds[i];
        if (id === keepId) {
          continue;
        }
        let dir: string = '';
        let amount: number = 0;
        let acc: number = 0;
        let source: string = '';
        let orderNo: string = '';
        let merchantNo: string = '';
        let statusRaw: string = '';
        let note: string = '';
        let catId: number = 0;
        const rs = await store.querySql(
          `SELECT direction,amount_cents,IFNULL(account_id,0) AS acc_id,source,
                  order_no,merchant_no,status_raw,note,IFNULL(category_id,0) AS cat_id
             FROM txn WHERE id=?`, [id]);
        if (rs.goToFirstRow()) {
          dir = rs.getString(rs.getColumnIndex('direction'));
          amount = rs.getLong(rs.getColumnIndex('amount_cents'));
          acc = rs.getLong(rs.getColumnIndex('acc_id'));
          source = rs.getString(rs.getColumnIndex('source'));
          orderNo = rs.getString(rs.getColumnIndex('order_no'));
          merchantNo = rs.getString(rs.getColumnIndex('merchant_no'));
          statusRaw = rs.getString(rs.getColumnIndex('status_raw'));
          note = rs.getString(rs.getColumnIndex('note'));
          catId = rs.getLong(rs.getColumnIndex('cat_id'));
        }
        rs.close();
        if (acc === 0) {
          continue;
        }
        if (source !== 'TRANSFER_FEE' && amount > 0) {
          await DBManager.applyToBalance(acc, dir, -amount);
        }
        await store.executeSql('DELETE FROM txn WHERE id=?', [id]);
        await store.executeSql(
          `UPDATE txn SET
              order_no = CASE WHEN order_no IS NULL OR order_no='' THEN ? ELSE order_no END,
              merchant_no = CASE WHEN merchant_no IS NULL OR merchant_no='' THEN ? ELSE merchant_no END,
              status_raw = CASE WHEN status_raw IS NULL OR status_raw='' THEN ? ELSE status_raw END,
              note = CASE WHEN note IS NULL OR note='' THEN ? ELSE note END,
              category_id = CASE WHEN category_id IS NULL THEN ? ELSE category_id END
            WHERE id=?`,
          [orderNo, merchantNo, statusRaw, note, catId > 0 ? catId : null, keepId]);
        n++;
      }
      await store.commit();
      return n;
    } catch (err) {
      await store.rollBack();
      throw err as Error;
    }
  }

  static isManualLike(source: string): boolean {
    return source === 'MANUAL' || source === 'AUTO' || source === 'RECURRING';
  }

  static sourceLabelOf(source: string): string {
    if (source === 'MANUAL') {
      return '手动';
    }
    if (source === 'AUTO') {
      return '识别';
    }
    if (source === 'RECURRING') {
      return '周期';
    }
    if (source === 'ALIPAY') {
      return '支付宝账单';
    }
    if (source === 'WECHAT') {
      return '微信账单';
    }
    if (source === 'TRANSFER_FEE') {
      return '转账手续费';
    }
    return source;
  }

  /** HH:mm:ss */
  static clockOf(at: number): string {
    const d = new Date(at);
    const h = d.getHours().toString().padStart(2, '0');
    const m = d.getMinutes().toString().padStart(2, '0');
    const s = d.getSeconds().toString().padStart(2, '0');
    return `${h}:${m}:${s}`;
  }

  // ==== 账户 / 分类 自定义（新增 / 改名 / 删除）====

  /** 账户类型的中文标签 */
  static accountTypeLabel(type: string): string {
    if (type === 'cash') {
      return '现金';
    }
    if (type === 'ewallet') {
      return '电子钱包';
    }
    if (type === 'investment') {
      return '理财';
    }
    if (type === 'credit') {
      return '信用卡';
    }
    if (type === 'loan') {
      return '贷款';
    }
    return '银行卡';
  }

  /** 账户类型列表：内置 + 自定义，按 sort_order 排 */
  static async listAccountTypes(): Promise<AccTypeRow[]> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      'SELECT id,code,name,color,is_liability,include_in_net_default,is_builtin,sort_order FROM account_type ORDER BY sort_order,id');
    const list: AccTypeRow[] = [];
    while (rs.goToNextRow()) {
      list.push(DBManager.typeRowOf(rs));
    }
    rs.close();
    return list;
  }

  /** 按 code 查类型，查不到返回 null（类型被删但账户还留着 code 时用） */
  static async accountTypeByCode(code: string): Promise<AccTypeRow | null> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      'SELECT id,code,name,color,is_liability,include_in_net_default,is_builtin,sort_order FROM account_type WHERE code=?',
      [code]);
    let row: AccTypeRow | null = null;
    if (rs.goToFirstRow()) {
      row = DBManager.typeRowOf(rs);
    }
    rs.close();
    return row;
  }

  private static typeRowOf(rs: relationalStore.ResultSet): AccTypeRow {
    return {
      id: rs.getLong(rs.getColumnIndex('id')),
      code: rs.getString(rs.getColumnIndex('code')),
      name: rs.getString(rs.getColumnIndex('name')),
      color: rs.getString(rs.getColumnIndex('color')),
      isLiability: rs.getLong(rs.getColumnIndex('is_liability')),
      includeInNetDefault: rs.getLong(rs.getColumnIndex('include_in_net_default')),
      isBuiltin: rs.getLong(rs.getColumnIndex('is_builtin')),
      sortOrder: rs.getLong(rs.getColumnIndex('sort_order'))
    };
  }

  /** 新增自定义类型：isLiability=1 表示这是欠钱的那类（信用卡、房贷…） */
  static async addAccountType(name: string, color: string, isLiability: number, includeInNet: number): Promise<AccTypeRow> {
    const store = DBManager.getStore();
    let order = 1;
    const rs = await store.querySql('SELECT IFNULL(MAX(sort_order),0) AS s FROM account_type');
    if (rs.goToFirstRow()) {
      order = rs.getLong(rs.getColumnIndex('s')) + 10;
    }
    rs.close();
    const tmpCode = 'u' + Date.now();
    await store.executeSql(
      `INSERT INTO account_type(code,name,color,is_liability,include_in_net_default,is_builtin,sort_order)
       VALUES(?,?,?,?,?,0,?)`,
      [tmpCode, name, color, isLiability, includeInNet, order]);
    const id = await DBManager.lastInsertId();
    const code = 'u' + id;
    await store.executeSql('UPDATE account_type SET code=? WHERE id=?', [code, id]);
    return {
      id: id, code: code, name: name, color: color, isLiability: isLiability,
      includeInNetDefault: includeInNet, isBuiltin: 0, sortOrder: order
    };
  }

  /** 类型改名 */
  static async renameAccountType(id: number, name: string): Promise<void> {
    const store = DBManager.getStore();
    await store.executeSql('UPDATE account_type SET name=? WHERE id=?', [name, id]);
  }

  /** 类型换色 */
  static async setAccountTypeColor(id: number, color: string): Promise<void> {
    const store = DBManager.getStore();
    await store.executeSql('UPDATE account_type SET color=? WHERE id=?', [color, id]);
  }

  /**
   * 删除自定义类型：内置的不让删；还有账户在用的也不让删，
   * 先把那些账户改成别的类型再删。
   */
  static async deleteAccountType(id: number): Promise<void> {
    const store = DBManager.getStore();
    let builtin = 0;
    let name = '';
    const rs = await store.querySql('SELECT name,is_builtin FROM account_type WHERE id=?', [id]);
    if (rs.goToFirstRow()) {
      name = rs.getString(rs.getColumnIndex('name'));
      builtin = rs.getLong(rs.getColumnIndex('is_builtin'));
    }
    rs.close();
    if (builtin === 1) {
      throw new Error(`「${name}」是内置类型，不能删；想换名字的话直接改名`);
    }
    let used = 0;
    const rs2 = await store.querySql(
      'SELECT COUNT(*) AS c FROM account WHERE type=(SELECT code FROM account_type WHERE id=?) AND inactive=0', [id]);
    if (rs2.goToFirstRow()) {
      used = rs2.getLong(rs2.getColumnIndex('c'));
    }
    rs2.close();
    if (used > 0) {
      throw new Error(`还有 ${used} 个账户在用「${name}」，先把它们改成别的类型再删`);
    }
    await store.executeSql('DELETE FROM account_type WHERE id=?', [id]);
  }

  /** 把某个账户挂到另一种类型上，负债属性跟着类型走 */
  static async setAccountType(accountId: number, code: string): Promise<void> {
    const store = DBManager.getStore();
    const t = await DBManager.accountTypeByCode(code);
    const liability = t ? t.isLiability : 0;
    await store.executeSql('UPDATE account SET type=?, is_liability=? WHERE id=?', [code, liability, accountId]);
  }

  /** 分类类型的中文标签 */
  static categoryKindLabel(kind: string): string {
    if (kind === 'income') {
      return '收入';
    }
    if (kind === 'excluded') {
      return '不计收支';
    }
    return '支出';
  }

  /** 取同一连接上刚插入那行的 id */
  private static async lastInsertId(): Promise<number> {
    const store = DBManager.getStore();
    let id = 0;
    const rs = await store.querySql('SELECT last_insert_rowid() AS id');
    if (rs.goToFirstRow()) {
      id = rs.getLong(rs.getColumnIndex('id'));
    }
    rs.close();
    return id;
  }

  /** 账户列表 + 每个账户的流水笔数 */
  static async accountStats(): Promise<AccountStat[]> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      `SELECT a.id,a.name,a.type,a.balance_cents,a.is_liability,a.include_in_net,
              IFNULL((SELECT COUNT(*) FROM txn t WHERE t.account_id=a.id),0) AS cnt
       FROM account a WHERE a.inactive=0 ORDER BY a.sort_order, a.id`);
    const list: AccountStat[] = [];
    while (rs.goToNextRow()) {
      const row: AccountStat = {
        id: rs.getLong(rs.getColumnIndex('id')),
        name: rs.getString(rs.getColumnIndex('name')),
        type: rs.getString(rs.getColumnIndex('type')),
        balanceCents: rs.getLong(rs.getColumnIndex('balance_cents')),
        isLiability: rs.getLong(rs.getColumnIndex('is_liability')),
        includeInNet: rs.getLong(rs.getColumnIndex('include_in_net')),
        txnCount: rs.getLong(rs.getColumnIndex('cnt'))
      };
      list.push(row);
    }
    rs.close();
    return list;
  }

  /** 分类列表 + 每个分类的流水笔数 */
  static async categoryStats(): Promise<CategoryStat[]> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      `SELECT c.id,c.name,c.kind,
              IFNULL((SELECT COUNT(*) FROM txn t WHERE t.category_id=c.id),0) AS cnt
       FROM category c ORDER BY c.sort_order, c.id`);
    const list: CategoryStat[] = [];
    while (rs.goToNextRow()) {
      const row: CategoryStat = {
        id: rs.getLong(rs.getColumnIndex('id')),
        name: rs.getString(rs.getColumnIndex('name')),
        kind: rs.getString(rs.getColumnIndex('kind')),
        txnCount: rs.getLong(rs.getColumnIndex('cnt'))
      };
      list.push(row);
    }
    rs.close();
    return list;
  }

  /**
   * 新增账户。type=credit/loan 按负债处理；includeInNet=1 计入净资产。
   * 返回新账户 id。
   */
  static async addAccount(name: string, type: string, balanceCents: number, includeInNet: number): Promise<number> {
    const store = DBManager.getStore();
    let order = 10;
    const rs = await store.querySql('SELECT IFNULL(MAX(sort_order),0) AS s FROM account');
    if (rs.goToFirstRow()) {
      order = rs.getLong(rs.getColumnIndex('s')) + 10;
    }
    rs.close();
    const t = await DBManager.accountTypeByCode(type);
    const liability = t ? t.isLiability : 0;
    await store.executeSql(
      'INSERT INTO account(name,type,balance_cents,is_liability,include_in_net,sort_order) VALUES(?,?,?,?,?,?)',
      [name, type, balanceCents, liability, includeInNet, order]);
    return DBManager.lastInsertId();
  }

  /** 账户改名（流水按 id 关联，名字会跟着变） */
  static async renameAccount(id: number, name: string): Promise<void> {
    const store = DBManager.getStore();
    await store.executeSql('UPDATE account SET name=? WHERE id=?', [name, id]);
  }

  /**
   * 账户上移/下移：dir=-1 上移，dir=1 下移。
   * 把整组序号重编成 1..n 再交换目标两位，脏排序也能自愈。
   * 已经在头/尾就返回 false。
   */
  static async moveAccount(id: number, dir: number): Promise<boolean> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      'SELECT id,sort_order FROM account WHERE inactive=0 ORDER BY sort_order, id');
    const ids: number[] = [];
    while (rs.goToNextRow()) {
      ids.push(rs.getLong(rs.getColumnIndex('id')));
    }
    rs.close();
    const pos = ids.indexOf(id);
    const target = pos + dir;
    if (pos < 0 || target < 0 || target >= ids.length) {
      return false;
    }
    const order: number[] = [];
    for (let i = 0; i < ids.length; i++) {
      order.push(i + 1);
    }
    const tmp = order[pos];
    order[pos] = order[target];
    order[target] = tmp;
    await store.beginTransaction();
    try {
      for (let i = 0; i < ids.length; i++) {
        await store.executeSql('UPDATE account SET sort_order=? WHERE id=?', [order[i], ids[i]]);
      }
      await store.commit();
    } catch (err) {
      await store.rollBack();
      throw err as Error;
    }
    return true;
  }

  /**
   * 删除账户。只在「没有流水引用、余额为 0」时才允许，
   * 否则抛错，把原因交给页面提示。
   */
  static async deleteAccount(id: number): Promise<void> {
    const store = DBManager.getStore();
    let cnt = 0;
    let balance = 0;
    let name = '';
    const rs = await store.querySql(
      'SELECT a.name,a.balance_cents,IFNULL((SELECT COUNT(*) FROM txn t WHERE t.account_id=a.id),0) AS c FROM account a WHERE a.id=?', [id]);
    if (rs.goToFirstRow()) {
      name = rs.getString(rs.getColumnIndex('name'));
      balance = rs.getLong(rs.getColumnIndex('balance_cents'));
      cnt = rs.getLong(rs.getColumnIndex('c'));
    }
    rs.close();
    if (cnt > 0) {
      throw new Error(`「${name}」下面还有 ${cnt} 笔流水，先把那些流水的账户改掉才能删`);
    }
    if (balance !== 0) {
      throw new Error(`「${name}」余额还不是 0，先把它校准成 0 再删`);
    }
    await store.executeSql('DELETE FROM account WHERE id=?', [id]);
    await store.executeSql('DELETE FROM snapshot WHERE account_id=?', [id]);
    await store.executeSql('DELETE FROM balance_anchor WHERE account_id=?', [id]);
  }

  /** 新增分类，kind=expense/income/excluded，返回新 id */
  static async addCategory(name: string, kind: string): Promise<number> {
    const store = DBManager.getStore();
    let order = 1;
    const rs = await store.querySql('SELECT IFNULL(MAX(sort_order),0) AS s FROM category');
    if (rs.goToFirstRow()) {
      order = rs.getLong(rs.getColumnIndex('s')) + 1;
    }
    rs.close();
    await store.executeSql('INSERT INTO category(name,parent_id,kind,sort_order) VALUES(?,NULL,?,?)',
      [name, kind, order]);
    return DBManager.lastInsertId();
  }

  /** 分类改名 */
  static async renameCategory(id: number, name: string): Promise<void> {
    const store = DBManager.getStore();
    await store.executeSql('UPDATE category SET name=? WHERE id=?', [name, id]);
  }

  /** 分类上移/下移：dir=-1 上移，dir=1 下移；头/尾返回 false */
  static async moveCategory(id: number, dir: number): Promise<boolean> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      'SELECT id,sort_order FROM category WHERE parent_id IS NULL ORDER BY sort_order, id');
    const ids: number[] = [];
    while (rs.goToNextRow()) {
      ids.push(rs.getLong(rs.getColumnIndex('id')));
    }
    rs.close();
    const pos = ids.indexOf(id);
    const target = pos + dir;
    if (pos < 0 || target < 0 || target >= ids.length) {
      return false;
    }
    const order: number[] = [];
    for (let i = 0; i < ids.length; i++) {
      order.push(i + 1);
    }
    const tmp = order[pos];
    order[pos] = order[target];
    order[target] = tmp;
    await store.beginTransaction();
    try {
      for (let i = 0; i < ids.length; i++) {
        await store.executeSql('UPDATE category SET sort_order=? WHERE id=?', [order[i], ids[i]]);
      }
      await store.commit();
    } catch (err) {
      await store.rollBack();
      throw err as Error;
    }
    return true;
  }

  /** 删除分类。有流水引用时拒绝，避免流水变成「待归类」 */
  static async deleteCategory(id: number): Promise<void> {
    const store = DBManager.getStore();
    let cnt = 0;
    let name = '';
    const rs = await store.querySql(
      'SELECT c.name,IFNULL((SELECT COUNT(*) FROM txn t WHERE t.category_id=c.id),0) AS c2 FROM category c WHERE c.id=?', [id]);
    if (rs.goToFirstRow()) {
      name = rs.getString(rs.getColumnIndex('name'));
      cnt = rs.getLong(rs.getColumnIndex('c2'));
    }
    rs.close();
    if (cnt > 0) {
      throw new Error(`「${name}」下面还有 ${cnt} 笔流水，先把那些流水的分类改掉才能删`);
    }
    await store.executeSql('DELETE FROM category WHERE id=?', [id]);
    await store.executeSql('DELETE FROM budget WHERE category_id=?', [id]);
    await store.executeSql('DELETE FROM rule WHERE category_id=?', [id]);
  }

  // ==== 流水查询（按月 / 关键字 / 收支方向）====
  static async monthList(): Promise<MonthBucket[]> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      `SELECT substr(occurred_date,1,7) AS m, COUNT(*) AS c,
              SUM(CASE WHEN direction='OUT' AND is_transfer=0 THEN amount_cents ELSE 0 END) AS e
       FROM txn GROUP BY substr(occurred_date,1,7) ORDER BY m DESC`);
    const list: MonthBucket[] = [];
    while (rs.goToNextRow()) {
      const row: MonthBucket = {
        month: rs.getString(rs.getColumnIndex('m')),
        count: rs.getLong(rs.getColumnIndex('c')),
        expenseCents: rs.getLong(rs.getColumnIndex('e'))
      };
      list.push(row);
    }
    rs.close();
    return list;
  }

  /**
   * 查询流水：
   * - month 为空串表示不限月份，否则传 'YYYY-MM'
   * - keyword 同时匹配 交易对方 / 商品说明 / 备注；如果输入的是纯数字，还按金额匹配
   * - direction 为空串表示不限
   * - categoryId / accountId 为 0 表示不限，>0 按对应分类 / 账户过滤
   */
  static async searchTxns(month: string, keyword: string, direction: string,
                           offset: number, limit: number,
                           categoryId: number = 0, accountId: number = 0): Promise<TxnQueryResult> {
    const store = DBManager.getStore();
    const kw = keyword.trim();
    const whereParts: string[] = [];
    const args: Array<string | number> = [];
    if (month !== '') {
      whereParts.push('substr(t.occurred_date,1,7)=?');
      args.push(month);
    }
    if (direction !== '') {
      whereParts.push('t.direction=?');
      args.push(direction);
    }
    if (categoryId > 0) {
      whereParts.push('t.category_id=?');
      args.push(categoryId);
    }
    if (accountId > 0) {
      whereParts.push('t.account_id=?');
      args.push(accountId);
    }
    if (kw !== '') {
      const like = `%${kw}%`;
      const cents = DBManager.keywordCents(kw);
      if (cents >= 0) {
        whereParts.push('(t.peer LIKE ? OR t.desc LIKE ? OR t.note LIKE ? OR t.amount_cents=?)');
        args.push(like);
        args.push(like);
        args.push(like);
        args.push(cents);
      } else {
        whereParts.push('(t.peer LIKE ? OR t.desc LIKE ? OR t.note LIKE ?)');
        args.push(like);
        args.push(like);
        args.push(like);
      }
    }
    const where = whereParts.length === 0 ? '' : `WHERE ${whereParts.join(' AND ')}`;

    const result: TxnQueryResult = {
      items: [],
      totalCount: 0,
      expenseCents: 0,
      incomeCents: 0,
      hasMore: false
    };

    const rsCount = await store.querySql(
      `SELECT COUNT(*) AS c,
              SUM(CASE WHEN t.direction='OUT' THEN t.amount_cents ELSE 0 END) AS e,
              SUM(CASE WHEN t.direction='IN' THEN t.amount_cents ELSE 0 END) AS i
       FROM txn t ${where}`, args);
    if (rsCount.goToFirstRow()) {
      result.totalCount = rsCount.getLong(rsCount.getColumnIndex('c'));
      result.expenseCents = rsCount.getLong(rsCount.getColumnIndex('e'));
      result.incomeCents = rsCount.getLong(rsCount.getColumnIndex('i'));
    }
    rsCount.close();

    const pageArgs: Array<string | number> = [];
    for (let i = 0; i < args.length; i++) {
      pageArgs.push(args[i]);
    }
    pageArgs.push(limit);
    pageArgs.push(offset);
    const rs = await store.querySql(
      `SELECT t.id,t.occurred_at,t.occurred_date,t.direction,t.amount_cents,t.discount_cents,
              t.peer,t.desc,t.note,t.source,
              IFNULL(c.name,'待归类') AS category_name, IFNULL(a.name,'') AS account_name
       FROM txn t
       LEFT JOIN category c ON c.id = t.category_id
       LEFT JOIN account a ON a.id = t.account_id
       ${where}
       ORDER BY t.occurred_at DESC LIMIT ? OFFSET ?`, pageArgs);
    while (rs.goToNextRow()) {
      const row: TxnView = {
        id: rs.getLong(rs.getColumnIndex('id')),
        occurredAt: rs.getLong(rs.getColumnIndex('occurred_at')),
        occurredDate: rs.getString(rs.getColumnIndex('occurred_date')),
        direction: rs.getString(rs.getColumnIndex('direction')),
        amountCents: rs.getLong(rs.getColumnIndex('amount_cents')),
        discountCents: rs.getLong(rs.getColumnIndex('discount_cents')),
        peer: rs.getString(rs.getColumnIndex('peer')),
        desc: rs.getString(rs.getColumnIndex('desc')),
        note: rs.getString(rs.getColumnIndex('note')),
        source: rs.getString(rs.getColumnIndex('source')),
        categoryName: rs.getString(rs.getColumnIndex('category_name')),
        accountName: rs.getString(rs.getColumnIndex('account_name'))
      };
      result.items.push(row);
    }
    rs.close();
    result.hasMore = offset + result.items.length < result.totalCount;
    return result;
  }

  /** 某一组账户的流水（分页），字段与 searchTxns 一致 */
  static async accountTxns(accountIds: number[], offset: number, limit: number): Promise<TxnQueryResult> {
    const result: TxnQueryResult = {
      items: [], totalCount: 0, expenseCents: 0, incomeCents: 0, hasMore: false
    };
    if (accountIds.length === 0) {
      return result;
    }
    const store = DBManager.getStore();
    const ids = accountIds.join(',');
    const where = `WHERE t.account_id IN (${ids})`;

    const rsCount = await store.querySql(
      `SELECT COUNT(*) AS c,
              SUM(CASE WHEN t.direction='OUT' THEN t.amount_cents ELSE 0 END) AS e,
              SUM(CASE WHEN t.direction='IN' THEN t.amount_cents ELSE 0 END) AS i
       FROM txn t ${where}`);
    if (rsCount.goToFirstRow()) {
      result.totalCount = rsCount.getLong(rsCount.getColumnIndex('c'));
      result.expenseCents = rsCount.getLong(rsCount.getColumnIndex('e'));
      result.incomeCents = rsCount.getLong(rsCount.getColumnIndex('i'));
    }
    rsCount.close();

    const rs = await store.querySql(
      `SELECT t.id,t.occurred_at,t.occurred_date,t.direction,t.amount_cents,t.discount_cents,
              t.peer,t.desc,t.note,t.source,
              IFNULL(c.name,'待归类') AS category_name, IFNULL(a.name,'') AS account_name
       FROM txn t
       LEFT JOIN category c ON c.id = t.category_id
       LEFT JOIN account a ON a.id = t.account_id
       ${where}
       ORDER BY t.occurred_at DESC LIMIT ? OFFSET ?`, [limit, offset]);
    while (rs.goToNextRow()) {
      const row: TxnView = {
        id: rs.getLong(rs.getColumnIndex('id')),
        occurredAt: rs.getLong(rs.getColumnIndex('occurred_at')),
        occurredDate: rs.getString(rs.getColumnIndex('occurred_date')),
        direction: rs.getString(rs.getColumnIndex('direction')),
        amountCents: rs.getLong(rs.getColumnIndex('amount_cents')),
        discountCents: rs.getLong(rs.getColumnIndex('discount_cents')),
        peer: rs.getString(rs.getColumnIndex('peer')),
        desc: rs.getString(rs.getColumnIndex('desc')),
        note: rs.getString(rs.getColumnIndex('note')),
        source: rs.getString(rs.getColumnIndex('source')),
        categoryName: rs.getString(rs.getColumnIndex('category_name')),
        accountName: rs.getString(rs.getColumnIndex('account_name'))
      };
      result.items.push(row);
    }
    rs.close();
    result.hasMore = offset + result.items.length < result.totalCount;
    return result;
  }

  /** 关键字是金额（如 12 / 12.5 / ¥12.5）时返回对应分，否则返回 -1 */
  static keywordCents(kw: string): number {
    let text = kw;
    if (text.startsWith('¥')) {
      text = text.substring(1);
    }
    if (text === '' || !/^[0-9]+(\.[0-9]{1,2})?$/.test(text)) {
      return -1;
    }
    const v = Number.parseFloat(text);
    if (Number.isNaN(v)) {
      return -1;
    }
    return Math.round(v * 100);
  }

  // ==== 分类预算（period='*' 表示长期沿用的月度额度；category_id=0 表示月度总上限）====

  /** 读一个偏好设置，没有就返回空串 */
  static async getPref(key: string): Promise<string> {
    const store = DBManager.getStore();
    const rs = await store.querySql('SELECT val FROM pref WHERE key=?', [key]);
    let v = '';
    if (rs.goToFirstRow()) {
      v = rs.getString(rs.getColumnIndex('val'));
    }
    rs.close();
    return v;
  }

  /** 写一个偏好设置 */
  static async setPref(key: string, val: string): Promise<void> {
    const store = DBManager.getStore();
    await store.executeSql('DELETE FROM pref WHERE key=?', [key]);
    await store.executeSql('INSERT INTO pref(key,val) VALUES(?,?)', [key, val]);
  }

  // ==== 自动记账：识别规则 + 识别出来的账 ====

  /** 全部识别规则，按 sort_order、id 排 */
  static async listAutoRules(): Promise<AutoRuleRow[]> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      'SELECT id,name,kind,pattern,target_id,enabled,sort_order FROM auto_rule ORDER BY sort_order,id');
    const list: AutoRuleRow[] = [];
    while (rs.goToNextRow()) {
      const row: AutoRuleRow = {
        id: rs.getLong(rs.getColumnIndex('id')),
        name: rs.getString(rs.getColumnIndex('name')),
        kind: rs.getString(rs.getColumnIndex('kind')),
        pattern: rs.getString(rs.getColumnIndex('pattern')),
        targetId: rs.getLong(rs.getColumnIndex('target_id')),
        enabled: rs.getLong(rs.getColumnIndex('enabled')),
        sortOrder: rs.getLong(rs.getColumnIndex('sort_order'))
      };
      list.push(row);
    }
    rs.close();
    return list;
  }

  /** 新增一条识别规则，返回新的 id */
  static async addAutoRule(name: string, kind: string, pattern: string, targetId: number): Promise<number> {
    const store = DBManager.getStore();
    const rs = await store.querySql('SELECT IFNULL(MAX(sort_order),0) AS m FROM auto_rule');
    let maxOrder = 0;
    if (rs.goToFirstRow()) {
      maxOrder = rs.getLong(rs.getColumnIndex('m'));
    }
    rs.close();
    await store.executeSql(
      'INSERT INTO auto_rule(name,kind,pattern,target_id,enabled,sort_order) VALUES(?,?,?,?,1,?)',
      [name, kind, pattern, targetId, maxOrder + 10]);
    const idRs = await store.querySql('SELECT MAX(id) AS m FROM auto_rule');
    let newId = 0;
    if (idRs.goToFirstRow()) {
      newId = idRs.getLong(idRs.getColumnIndex('m'));
    }
    idRs.close();
    return newId;
  }

  /** 改一条识别规则（名称 / 用途 / 匹配词 / 目标分类） */
  static async updateAutoRule(id: number, name: string, kind: string, pattern: string,
    targetId: number): Promise<void> {
    const store = DBManager.getStore();
    await store.executeSql(
      'UPDATE auto_rule SET name=?,kind=?,pattern=?,target_id=? WHERE id=?',
      [name, kind, pattern, targetId, id]);
  }

  /** 启用 / 停用某条规则 */
  static async setAutoRuleEnabled(id: number, enabled: number): Promise<void> {
    const store = DBManager.getStore();
    await store.executeSql('UPDATE auto_rule SET enabled=? WHERE id=?', [enabled, id]);
  }

  /** 删掉一条识别规则 */
  static async deleteAutoRule(id: number): Promise<void> {
    const store = DBManager.getStore();
    await store.executeSql('DELETE FROM auto_rule WHERE id=?', [id]);
  }

  /**
   * 把识别出来的账单落库。
   * source 记 AUTO，与手动记一样联动账户余额；
   * 两分钟内同方向同金额同账户（不分来源）已经记过，就当重复，返回 false。
   */
  static async addAutoTxn(direction: string, amountCents: number, categoryId: number,
    accountId: number, peer: string, note: string, at: number, engine: string): Promise<boolean> {
    const store = DBManager.getStore();
    const atSec = DBManager.toSecond(at);
    if (await DBManager.findDupTxn(direction, amountCents, accountId, atSec, 120000) > 0) {
      return false;
    }
    const date = DBManager.formatDate(atSec);
    const dedupKey = `AUTO:${atSec}:${amountCents}:${peer}:${Math.floor(Math.random() * 100000)}`;
    const noteText = note !== '' ? note : `自动识别（${engine}）`;
    await store.executeSql(
      `INSERT INTO txn(occurred_at,occurred_date,direction,amount_cents,discount_cents,
        category_id,account_id,peer,desc,source,order_no,merchant_no,status_raw,
        dedup_key,note,is_transfer,created_at)
       VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
      [atSec, date, direction, amountCents, 0, categoryId > 0 ? categoryId : null,
        accountId > 0 ? accountId : null, peer, '', 'AUTO', '', '', '',
        dedupKey, noteText, 0, Date.now()]
    );
    if (accountId > 0) {
      await DBManager.applyToBalance(accountId, direction, amountCents);
    }
    return true;
  }

  /**
   * 设/改某个分类的月度额度，0 表示取消。
   * 同时写当月快照（period='YYYY-MM'），这样月底之后再看历史，额度还是当时那个值。
   */
  static async setBudget(categoryId: number, limitCents: number, monthPeriod: string = ''): Promise<void> {
    const store = DBManager.getStore();
    const periods: string[] = ['*'];
    if (monthPeriod !== '' && monthPeriod !== '*') {
      periods.push(monthPeriod);
    }
    for (let i = 0; i < periods.length; i++) {
      await store.executeSql('DELETE FROM budget WHERE period=? AND category_id=?', [periods[i], categoryId]);
      if (limitCents > 0) {
        await store.executeSql(
          'INSERT INTO budget(category_id,period,limit_cents,alert_ratio) VALUES(?,?,?,?)',
          [categoryId, periods[i], limitCents, 80]);
      }
    }
  }

  /** 某月还没有快照时，按当前「每月通用额度」补一份；已有就什么都不做 */
  static async ensureMonthSnapshot(period: string): Promise<void> {
    if (period === '' || period === '*') {
      return;
    }
    const store = DBManager.getStore();
    const rs = await store.querySql('SELECT COUNT(*) AS c FROM budget WHERE period=?', [period]);
    let count = 0;
    while (rs.goToNextRow()) {
      count = rs.getLong(rs.getColumnIndex('c'));
    }
    rs.close();
    if (count > 0) {
      return;
    }
    await store.executeSql(
      `INSERT INTO budget(category_id,period,limit_cents,alert_ratio)
       SELECT category_id,?,limit_cents,alert_ratio FROM budget WHERE period=?`, [period, '*']);
  }

  /** 某月的额度表：先取每月通用，再用该月快照覆盖 */
  private static async monthLimits(period: string): Promise<Map<number, number>> {
    const store = DBManager.getStore();
    const map: Map<number, number> = new Map<number, number>();
    const generic = await store.querySql('SELECT category_id,limit_cents FROM budget WHERE period=?', ['*']);
    while (generic.goToNextRow()) {
      map.set(generic.getLong(generic.getColumnIndex('category_id')),
        generic.getLong(generic.getColumnIndex('limit_cents')));
    }
    generic.close();
    if (period !== '*' && period !== '') {
      const snap = await store.querySql('SELECT category_id,limit_cents FROM budget WHERE period=?', [period]);
      while (snap.goToNextRow()) {
        map.set(snap.getLong(snap.getColumnIndex('category_id')),
          snap.getLong(snap.getColumnIndex('limit_cents')));
      }
      snap.close();
    }
    return map;
  }

  /** 年度额度表：category_id=0 是年度总额，其余是分类年度额度 */
  static async yearLimits(year: string): Promise<Map<number, number>> {
    const store = DBManager.getStore();
    const map: Map<number, number> = new Map<number, number>();
    const rs = await store.querySql(
      'SELECT category_id,limit_cents FROM budget WHERE period=?', [year]);
    while (rs.goToNextRow()) {
      map.set(rs.getLong(rs.getColumnIndex('category_id')),
        rs.getLong(rs.getColumnIndex('limit_cents')));
    }
    rs.close();
    return map;
  }

  /** 设/改年度额度，categoryId 传 0 表示全年总额；cents 为 0 表示取消 */
  static async setYearLimit(year: string, categoryId: number, limitCents: number): Promise<void> {
    const store = DBManager.getStore();
    await store.executeSql('DELETE FROM budget WHERE period=? AND category_id=?', [year, categoryId]);
    if (limitCents > 0) {
      await store.executeSql(
        'INSERT INTO budget(category_id,period,limit_cents,alert_ratio) VALUES(?,?,?,?)',
        [categoryId, year, limitCents, 80]);
    }
  }

  /** 某年各分类支出（含未归类） */
  private static async yearSpendMap(year: string): Promise<Map<number, number>> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      `SELECT IFNULL(category_id,0) AS cid, SUM(amount_cents) AS s
       FROM txn WHERE substr(occurred_date,1,4)=? AND direction='OUT' AND is_transfer=0
       GROUP BY IFNULL(category_id,0)`, [year]);
    const map: Map<number, number> = new Map<number, number>();
    while (rs.goToNextRow()) {
      map.set(rs.getLong(rs.getColumnIndex('cid')), rs.getLong(rs.getColumnIndex('s')));
    }
    rs.close();
    return map;
  }

  /** 全年预算全景：年度总额 + 每个支出分类的年度额度、本年已花 */
  static async yearOverview(year: string): Promise<YearBudgetOverview> {
    const limits = await DBManager.yearLimits(year);
    const spend = await DBManager.yearSpendMap(year);
    const cats = await DBManager.listCategories();
    const overview: YearBudgetOverview = {
      year: year,
      totalLimitCents: limits.get(0) === undefined ? 0 : limits.get(0) as number,
      totalSpentCents: 0,
      items: [],
      uncategorizedCents: 0
    };
    const uncategorized = spend.get(0);
    overview.uncategorizedCents = uncategorized === undefined ? 0 : uncategorized as number;
    for (let i = 0; i < cats.length; i++) {
      const c = cats[i];
      if (c.kind !== 'expense') {
        continue;
      }
      const s = spend.get(c.id);
      const limit = limits.get(c.id);
      overview.items.push({
        categoryId: c.id,
        name: c.name,
        limitCents: limit === undefined ? 0 : limit as number,
        spentCents: s === undefined ? 0 : s as number,
        lastSpentCents: 0
      });
      overview.totalSpentCents += s === undefined ? 0 : s as number;
    }
    overview.totalSpentCents += overview.uncategorizedCents;
    return overview;
  }

  /** 最近 months 个自然月的预算执行情况（按时间正序，最后一个是本月） */
  static async budgetHistory(months: number): Promise<MonthBudgetStat[]> {
    const store = DBManager.getStore();
    const now = new Date();
    const list: MonthBudgetStat[] = [];
    for (let i = months - 1; i >= 0; i--) {
      const d = new Date(now.getFullYear(), now.getMonth() - i, 1);
      const mm = (d.getMonth() + 1).toString().padStart(2, '0');
      const period = `${d.getFullYear()}-${mm}`;
      const limits = await DBManager.monthLimits(period);
      const rs = await store.querySql(
        `SELECT IFNULL(SUM(amount_cents),0) AS s FROM txn
         WHERE substr(occurred_date,1,7)=? AND direction='OUT' AND is_transfer=0`, [period]);
      let spent = 0;
      while (rs.goToNextRow()) {
        spent = rs.getLong(rs.getColumnIndex('s'));
      }
      rs.close();
      list.push({
        period: period,
        limitCents: limits.get(0) === undefined ? 0 : limits.get(0) as number,
        spentCents: spent
      });
    }
    return list;
  }

  /** 某月各支出分类的额度与已花（历史展开用） */
  static async monthBreakdown(period: string): Promise<CategoryBudget[]> {
    const limits = await DBManager.monthLimits(period);
    const spend = await DBManager.spendMap(period);
    const cats = await DBManager.listCategories();
    const out: CategoryBudget[] = [];
    for (let i = 0; i < cats.length; i++) {
      const c = cats[i];
      if (c.kind !== 'expense') {
        continue;
      }
      const s = spend.get(c.id);
      const limit = limits.get(c.id);
      if ((s === undefined || s === 0) && (limit === undefined || limit === 0)) {
        continue;
      }
      out.push({
        categoryId: c.id,
        name: c.name,
        limitCents: limit === undefined ? 0 : limit as number,
        spentCents: s === undefined ? 0 : s as number,
        lastSpentCents: 0
      });
    }
    return out;
  }

  /** 某月各分类支出（含待归类，category_id 为 0 的那条是未归类合计） */
  private static async spendMap(period: string): Promise<Map<number, number>> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      `SELECT IFNULL(category_id,0) AS cid, SUM(amount_cents) AS s
       FROM txn WHERE substr(occurred_date,1,7)=? AND direction='OUT' AND is_transfer=0
       GROUP BY IFNULL(category_id,0)`, [period]);
    const map: Map<number, number> = new Map<number, number>();
    while (rs.goToNextRow()) {
      map.set(rs.getLong(rs.getColumnIndex('cid')), rs.getLong(rs.getColumnIndex('s')));
    }
    rs.close();
    return map;
  }

  /** 预算全景：总额度 + 每个支出分类的额度、本月已花、上月已花 */
  static async budgetOverview(period: string, lastPeriod: string): Promise<BudgetOverview> {
    const limits = await DBManager.monthLimits(period);

    const nowSpend = await DBManager.spendMap(period);
    const lastSpend = await DBManager.spendMap(lastPeriod);
    const cats = await DBManager.listCategories();

    const overview: BudgetOverview = {
      period: period,
      totalLimitCents: limits.get(0) === undefined ? 0 : limits.get(0) as number,
      totalSpentCents: 0,
      items: [],
      uncategorizedCents: 0
    };
    const totalInMap = nowSpend.get(0);
    overview.uncategorizedCents = totalInMap === undefined ? 0 : totalInMap as number;

    for (let i = 0; i < cats.length; i++) {
      const c = cats[i];
      if (c.kind !== 'expense') {
        continue;
      }
      let spent = 0;
      const s = nowSpend.get(c.id);
      if (s !== undefined) {
        spent = s as number;
      }
      let last = 0;
      const l = lastSpend.get(c.id);
      if (l !== undefined) {
        last = l as number;
      }
      const limit = limits.get(c.id);
      const item: CategoryBudget = {
        categoryId: c.id,
        name: c.name,
        limitCents: limit === undefined ? 0 : limit as number,
        spentCents: spent,
        lastSpentCents: last
      };
      overview.items.push(item);
      overview.totalSpentCents += spent;
    }
    overview.totalSpentCents += overview.uncategorizedCents;
    return overview;
  }

  // ==== 内部转账（账户之间挪钱，本金不进收支；手续费算支出）====

  /**
   * 记一笔内部转账：转出账户减「金额 + 手续费」，转入账户加「金额」。
   * 本金不写 txn（不计收支）；手续费 > 0 时额外写一条 OUT 流水记进当月支出，
   * 撤销转账时这条手续费流水一起删掉。
   */
  static async addTransfer(fromId: number, toId: number, amountCents: number,
    feeCents: number, note: string, at: number): Promise<void> {
    if (fromId === toId) {
      throw new Error('转出和转入不能是同一个账户');
    }
    if (amountCents <= 0) {
      throw new Error('转账金额要大于 0');
    }
    if (feeCents < 0) {
      throw new Error('手续费不能是负数');
    }
    const store = DBManager.getStore();
    const dedupKey = `TR:${at}:${fromId}:${toId}:${amountCents}:${Math.floor(Math.random() * 100000)}`;
    await store.beginTransaction();
    try {
      await store.executeSql(
        `INSERT INTO transfer(occurred_at,from_account_id,to_account_id,amount_cents,fee_cents,
           kind,peer,note,dedup_key)
         VALUES(?,?,?,?,?,?,?,?,?)`,
        [at, fromId, toId, amountCents, feeCents, 'internal', '', note, dedupKey]
      );
      await store.executeSql('UPDATE account SET balance_cents = balance_cents - ? WHERE id = ?',
        [amountCents + feeCents, fromId]);
      await store.executeSql('UPDATE account SET balance_cents = balance_cents + ? WHERE id = ?',
        [amountCents, toId]);
      if (feeCents > 0) {
        await DBManager.insertTransferFeeTxn(store, fromId, feeCents, at, dedupKey);
      }
      await store.commit();
    } catch (err) {
      await store.rollBack();
      throw err as Error;
    }
  }

  /**
   * 转账手续费记一条支出流水：归到「转账手续费」分类，只进统计、不再联动余额
   * （余额上面已经扣过手续费了）。source 用 TRANSFER_FEE，
   * 编辑/删除这条流水时不会二次改余额。
   */
  private static async insertTransferFeeTxn(store: relationalStore.RdbStore, fromId: number,
    feeCents: number, at: number, transferKey: string): Promise<void> {
    const rs = await store.querySql("SELECT id FROM category WHERE name='转账手续费' LIMIT 1");
    let catId = 0;
    if (rs.goToFirstRow()) {
      catId = rs.getLong(rs.getColumnIndex('id'));
    }
    rs.close();
    await store.executeSql(
      `INSERT INTO txn(occurred_at,occurred_date,direction,amount_cents,discount_cents,
        category_id,account_id,peer,desc,source,order_no,merchant_no,status_raw,
        dedup_key,note,is_transfer,created_at)
       VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
      [at, DBManager.formatDate(at), Direction.OUT, feeCents, 0, catId, fromId, '',
        '内部转账手续费', 'TRANSFER_FEE', '', '', '', `TRFEE:${transferKey}`, '', 0, Date.now()]
    );
  }

  /** 最近若干笔内部转账（带账户名） */
  static async listTransfers(limit: number): Promise<TransferRow[]> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      `SELECT t.id,t.occurred_at,t.amount_cents,t.fee_cents,t.note,
              IFNULL(a.name,'—') AS from_name, IFNULL(b.name,'—') AS to_name
         FROM transfer t
         LEFT JOIN account a ON a.id = t.from_account_id
         LEFT JOIN account b ON b.id = t.to_account_id
        ORDER BY t.occurred_at DESC, t.id DESC
        LIMIT ?`, [limit]);
    const out: TransferRow[] = [];
    while (rs.goToNextRow()) {
      out.push({
        id: rs.getLong(rs.getColumnIndex('id')),
        occurredAt: rs.getLong(rs.getColumnIndex('occurred_at')),
        fromName: rs.getString(rs.getColumnIndex('from_name')),
        toName: rs.getString(rs.getColumnIndex('to_name')),
        amountCents: rs.getLong(rs.getColumnIndex('amount_cents')),
        feeCents: rs.getLong(rs.getColumnIndex('fee_cents')),
        note: rs.getString(rs.getColumnIndex('note'))
      });
    }
    rs.close();
    return out;
  }

  /** 删掉一笔内部转账，两边余额原路退回，连带删掉这笔的手续费流水 */
  static async deleteTransfer(id: number): Promise<void> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      'SELECT from_account_id,to_account_id,amount_cents,fee_cents,dedup_key FROM transfer WHERE id = ?', [id]);
    let fromId = 0;
    let toId = 0;
    let amount = 0;
    let fee = 0;
    let key = '';
    let found = false;
    if (rs.goToFirstRow()) {
      found = true;
      fromId = rs.getLong(rs.getColumnIndex('from_account_id'));
      toId = rs.getLong(rs.getColumnIndex('to_account_id'));
      amount = rs.getLong(rs.getColumnIndex('amount_cents'));
      fee = rs.getLong(rs.getColumnIndex('fee_cents'));
      key = rs.getString(rs.getColumnIndex('dedup_key'));
    }
    rs.close();
    if (!found) {
      throw new Error('这笔转账已经不存在了');
    }
    await store.beginTransaction();
    try {
      await store.executeSql('UPDATE account SET balance_cents = balance_cents + ? WHERE id = ?',
        [amount + fee, fromId]);
      await store.executeSql('UPDATE account SET balance_cents = balance_cents - ? WHERE id = ?',
        [amount, toId]);
      await store.executeSql('DELETE FROM txn WHERE dedup_key = ?', [`TRFEE:${key}`]);
      await store.executeSql('DELETE FROM transfer WHERE id = ?', [id]);
      await store.commit();
    } catch (err) {
      await store.rollBack();
      throw err as Error;
    }
  }

  // ==== 周期账单：房租、话费、订阅这类每月固定的一笔 ====

  static async listRecurring(): Promise<RecurringRow[]> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      `SELECT r.id, r.name, r.direction, r.amount_cents, r.category_id, r.account_id,
              r.day_of_month, r.note, r.enabled, r.last_period,
              IFNULL(c.name,'') AS cat_name, IFNULL(a.name,'') AS acc_name
       FROM recurring r
       LEFT JOIN category c ON c.id = r.category_id
       LEFT JOIN account a ON a.id = r.account_id
       ORDER BY r.enabled DESC, r.day_of_month, r.id`);
    const out: RecurringRow[] = [];
    while (rs.goToNextRow()) {
      out.push({
        id: rs.getLong(rs.getColumnIndex('id')),
        name: rs.getString(rs.getColumnIndex('name')),
        direction: rs.getString(rs.getColumnIndex('direction')),
        amountCents: rs.getLong(rs.getColumnIndex('amount_cents')),
        categoryId: rs.getLong(rs.getColumnIndex('category_id')),
        categoryName: rs.getString(rs.getColumnIndex('cat_name')),
        accountId: rs.getLong(rs.getColumnIndex('account_id')),
        accountName: rs.getString(rs.getColumnIndex('acc_name')),
        dayOfMonth: rs.getLong(rs.getColumnIndex('day_of_month')),
        note: rs.getString(rs.getColumnIndex('note')),
        enabled: rs.getLong(rs.getColumnIndex('enabled')),
        lastPeriod: rs.getString(rs.getColumnIndex('last_period'))
      });
    }
    rs.close();
    return out;
  }

  static async addRecurring(name: string, direction: string, amountCents: number,
    categoryId: number, accountId: number, dayOfMonth: number, note: string): Promise<number> {
    if (name.trim().length === 0) {
      throw new Error('名称不能为空');
    }
    if (amountCents <= 0) {
      throw new Error('金额要大于 0');
    }
    const day = dayOfMonth < 1 ? 1 : (dayOfMonth > 31 ? 31 : dayOfMonth);
    const store = DBManager.getStore();
    await store.executeSql(
      `INSERT INTO recurring(name,direction,amount_cents,category_id,account_id,
         day_of_month,note,enabled,last_period,sort_order,created_at)
       VALUES(?,?,?,?,?,?,?,1,'',0,?)`,
      [name.trim(), direction, amountCents, categoryId, accountId, day, note, Date.now()]
    );
    return DBManager.lastInsertId();
  }

  static async updateRecurring(id: number, name: string, direction: string, amountCents: number,
    categoryId: number, accountId: number, dayOfMonth: number, note: string): Promise<void> {
    if (name.trim().length === 0) {
      throw new Error('名称不能为空');
    }
    if (amountCents <= 0) {
      throw new Error('金额要大于 0');
    }
    const day = dayOfMonth < 1 ? 1 : (dayOfMonth > 31 ? 31 : dayOfMonth);
    const store = DBManager.getStore();
    await store.executeSql(
      `UPDATE recurring SET name=?,direction=?,amount_cents=?,category_id=?,account_id=?,
         day_of_month=?,note=? WHERE id=?`,
      [name.trim(), direction, amountCents, categoryId, accountId, day, note, id]
    );
  }

  static async setRecurringEnabled(id: number, enabled: number): Promise<void> {
    await DBManager.getStore().executeSql(
      'UPDATE recurring SET enabled = ? WHERE id = ?', [enabled, id]);
  }

  static async deleteRecurring(id: number): Promise<void> {
    await DBManager.getStore().executeSql('DELETE FROM recurring WHERE id = ?', [id]);
  }

  /** 这个月有多少天 */
  static monthDays(period: string): number {
    const y = Number.parseInt(period.substring(0, 4));
    const m = Number.parseInt(period.substring(5, 7));
    return new Date(y, m, 0).getDate();
  }

  /**
   * 本月到期、还没生成过的周期项。
   * 约定的日子超过当月天数（比如 31 号遇到 2 月）按月末算。
   */
  static async dueRecurring(period: string, todayDay: number): Promise<RecurringRow[]> {
    const all = await DBManager.listRecurring();
    const days = DBManager.monthDays(period);
    const out: RecurringRow[] = [];
    for (let i = 0; i < all.length; i++) {
      const r = all[i];
      if (r.enabled !== 1 || r.lastPeriod === period) {
        continue;
      }
      const due = r.dayOfMonth > days ? days : r.dayOfMonth;
      if (todayDay >= due) {
        out.push(r);
      }
    }
    return out;
  }

  /**
   * 把到期的周期项生成成流水，并把 last_period 推到本月。
   * 同一个月重复调用不会重复入账（dedup_key 是 REC:id:period）。
   */
  static async runRecurring(items: RecurringRow[], period: string): Promise<number> {
    const store = DBManager.getStore();
    const days = DBManager.monthDays(period);
    const y = Number.parseInt(period.substring(0, 4));
    const m = Number.parseInt(period.substring(5, 7));
    let done = 0;
    for (let i = 0; i < items.length; i++) {
      const it = items[i];
      if (it.lastPeriod === period) {
        continue;
      }
      const day = it.dayOfMonth > days ? days : it.dayOfMonth;
      const at = new Date(y, m - 1, day, 9, 0, 0).getTime();
      const date = `${period}-${day.toString().padStart(2, '0')}`;
      const key = `REC:${it.id}:${period}`;
      try {
        await store.executeSql(
          `INSERT INTO txn(occurred_at,occurred_date,direction,amount_cents,discount_cents,
            category_id,account_id,peer,desc,source,order_no,merchant_no,status_raw,
            dedup_key,note,is_transfer,created_at)
           VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
          [at, date, it.direction, it.amountCents, 0, it.categoryId, it.accountId,
            '', '', 'RECURRING', '', '', '', key, it.note, 0, Date.now()]
        );
        await DBManager.applyToBalance(it.accountId, it.direction, it.amountCents);
        done++;
      } catch (err) {
        // 已经生成过（dedup_key 冲突）就只推进月份
      }
      await store.executeSql('UPDATE recurring SET last_period = ? WHERE id = ?', [period, it.id]);
    }
    return done;
  }
}

export interface RecurringRow {
  id: number;
  name: string;
  direction: string;
  amountCents: number;
  categoryId: number;
  categoryName: string;
  accountId: number;
  accountName: string;
  dayOfMonth: number;
  note: string;
  enabled: number;
  lastPeriod: string;
}

export interface MonthSummary {
  incomeCents: number;
  expenseCents: number;
}

/** 待归类分组 */
export interface PendingGroup {
  peer: string;
  direction: string;
  count: number;
  amountCents: number;
  lastDate: string;
}

/** 查重扫描内部用的一行 */
interface DupScanRow {
  id: number;
  at: number;
  date: string;
  direction: string;
  amountCents: number;
  accId: number;
  source: string;
  peer: string;
  note: string;
  catName: string;
  accName: string;
}

/** 一组疑似重复里的一条流水 */
export interface DupItem {
  id: number;
  occurredAt: number;
  clock: string;
  sourceLabel: string;
  source: string;
  manualLike: boolean;
  catName: string;
  peer: string;
  note: string;
  keep: boolean;
}

/** 一组疑似重复 */
export interface DupGroup {
  key: string;
  kind: string;          // strict=时间贴得很近；day=同日同额但来源不同
  amountCents: number;
  direction: string;
  accountName: string;
  dateLabel: string;
  spanText: string;
  sortAt: number;
  items: DupItem[];
  keepId: number;
}

/** 一次扫描的结果 */
export interface DupScan {
  strict: number;
  day: number;
  groups: DupGroup[];
}

/** 单个分类的预算情况 */
export interface CategoryBudget {
  categoryId: number;
  name: string;
  limitCents: number;
  spentCents: number;
  lastSpentCents: number;
}

/** 预算全景 */
export interface BudgetOverview {
  period: string;
  totalLimitCents: number;
  totalSpentCents: number;
  items: CategoryBudget[];
  uncategorizedCents: number;
}

/** 全年预算全景（items 里 limitCents 是年度额度，spentCents 是本年已花） */
export interface YearBudgetOverview {
  year: string;
  totalLimitCents: number;
  totalSpentCents: number;
  items: CategoryBudget[];
  uncategorizedCents: number;
}

/** 历史某个月的预算执行情况 */
export interface MonthBudgetStat {
  period: string;
  limitCents: number;
  spentCents: number;
}

/** 曲线上的一个点 */
export interface NetPoint {
  date: string;
  netCents: number;
  fromSnapshot: boolean;
}

/** 一段净资产序列 */
export interface NetSeries {
  points: NetPoint[];
  incomeCents: number;
  expenseCents: number;
}

/** 一个月度分桶（月份筛选用） */
export interface MonthBucket {
  month: string;
  count: number;
  expenseCents: number;
}

/** 流水查询结果 */
export interface TxnQueryResult {
  items: TxnView[];
  totalCount: number;
  expenseCents: number;
  incomeCents: number;
  hasMore: boolean;
}
