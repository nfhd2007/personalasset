import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { DBManager } from './DBManager';
import { ENSURE_CATEGORIES } from './Schema';

/** 备份文件里的账户行 */
interface BkAccount {
  id: number;
  name: string;
  type: string;
  balance_cents: number;
  market_value_cents: number;
  is_liability: number;
  include_in_net: number;
  match_patterns: string;
  sort_order: number;
  owner_id: string;
  inactive: number;
}

interface BkCategory {
  id: number;
  name: string;
  parent_id: number | null;
  kind: string;
  sort_order: number;
}

interface BkTxn {
  id: number;
  occurred_at: number;
  occurred_date: string;
  direction: string;
  amount_cents: number;
  discount_cents: number;
  category_id: number | null;
  account_id: number | null;
  peer: string;
  desc: string;
  source: string;
  order_no: string;
  merchant_no: string;
  status_raw: string;
  dedup_key: string;
  note: string;
  is_transfer: number;
  created_at: number;
}

interface BkTransfer {
  id: number;
  occurred_at: number;
  from_account_id: number | null;
  to_account_id: number | null;
  amount_cents: number;
  fee_cents: number;
  kind: string;
  peer: string;
  note: string;
  dedup_key: string;
}

interface BkSnapshot {
  id: number;
  period: string;
  account_id: number;
  balance_cents: number;
  market_value_cents: number;
  taken_at: number;
}

interface BkAnchor {
  id: number;
  account_id: number;
  anchor_at: number;
  balance_cents: number;
  note: string;
}

interface BkBudget {
  id: number;
  category_id: number;
  period: string;
  limit_cents: number;
  alert_ratio: number;
}

/** 自定义账户类型（内置的由 Schema 预置，不进备份） */
interface BkAccType {
  code: string;
  name: string;
  color: string;
  is_liability: number;
  include_in_net_default: number;
  sort_order: number;
}

/** 整个备份文件 */
export interface BackupFile {
  app: string;
  version: number;
  exportedAt: number;
  accounts: BkAccount[];
  categories: BkCategory[];
  txns: BkTxn[];
  transfers: BkTransfer[];
  snapshots: BkSnapshot[];
  anchors: BkAnchor[];
  budgets: BkBudget[];
  accountTypes?: BkAccType[];
}

export interface RestoreStat {
  accounts: number;
  categories: number;
  txns: number;
}

export interface LocalBackup {
  name: string;
  size: number;
  mtime: number;
}

/**
 * 备份管理器：JSON 全量导出 / 恢复 / 沙箱内自动快照。
 * 不备份 rule 表——规则由代码生成，恢复后会重建。
 */
export class BackupManager {
  static async buildText(): Promise<string> {
    const store = DBManager.getStore();
    const file: BackupFile = {
      app: '个人资产',
      version: 1,
      exportedAt: Date.now(),
      accounts: [],
      categories: [],
      txns: [],
      transfers: [],
      snapshots: [],
      anchors: [],
      budgets: [],
      accountTypes: []
    };

    let rs = await store.querySql(
      `SELECT id,name,type,balance_cents,market_value_cents,is_liability,include_in_net,
              match_patterns,sort_order,owner_id,inactive FROM account ORDER BY id`);
    while (rs.goToNextRow()) {
      file.accounts.push({
        id: rs.getLong(rs.getColumnIndex('id')),
        name: rs.getString(rs.getColumnIndex('name')),
        type: rs.getString(rs.getColumnIndex('type')),
        balance_cents: rs.getLong(rs.getColumnIndex('balance_cents')),
        market_value_cents: rs.getLong(rs.getColumnIndex('market_value_cents')),
        is_liability: rs.getLong(rs.getColumnIndex('is_liability')),
        include_in_net: rs.getLong(rs.getColumnIndex('include_in_net')),
        match_patterns: rs.getString(rs.getColumnIndex('match_patterns')),
        sort_order: rs.getLong(rs.getColumnIndex('sort_order')),
        owner_id: rs.getString(rs.getColumnIndex('owner_id')),
        inactive: rs.getLong(rs.getColumnIndex('inactive'))
      });
    }
    rs.close();

    rs = await store.querySql('SELECT id,name,parent_id,kind,sort_order FROM category ORDER BY id');
    while (rs.goToNextRow()) {
      file.categories.push({
        id: rs.getLong(rs.getColumnIndex('id')),
        name: rs.getString(rs.getColumnIndex('name')),
        parent_id: rs.isColumnNull(rs.getColumnIndex('parent_id')) ? null : rs.getLong(rs.getColumnIndex('parent_id')),
        kind: rs.getString(rs.getColumnIndex('kind')),
        sort_order: rs.getLong(rs.getColumnIndex('sort_order'))
      });
    }
    rs.close();

    rs = await store.querySql(
      `SELECT id,occurred_at,occurred_date,direction,amount_cents,discount_cents,category_id,account_id,
              peer,desc,source,order_no,merchant_no,status_raw,dedup_key,note,is_transfer,created_at
       FROM txn ORDER BY id`);
    while (rs.goToNextRow()) {
      file.txns.push({
        id: rs.getLong(rs.getColumnIndex('id')),
        occurred_at: rs.getLong(rs.getColumnIndex('occurred_at')),
        occurred_date: rs.getString(rs.getColumnIndex('occurred_date')),
        direction: rs.getString(rs.getColumnIndex('direction')),
        amount_cents: rs.getLong(rs.getColumnIndex('amount_cents')),
        discount_cents: rs.getLong(rs.getColumnIndex('discount_cents')),
        category_id: rs.isColumnNull(rs.getColumnIndex('category_id')) ? null : rs.getLong(rs.getColumnIndex('category_id')),
        account_id: rs.isColumnNull(rs.getColumnIndex('account_id')) ? null : rs.getLong(rs.getColumnIndex('account_id')),
        peer: rs.getString(rs.getColumnIndex('peer')),
        desc: rs.getString(rs.getColumnIndex('desc')),
        source: rs.getString(rs.getColumnIndex('source')),
        order_no: rs.getString(rs.getColumnIndex('order_no')),
        merchant_no: rs.getString(rs.getColumnIndex('merchant_no')),
        status_raw: rs.getString(rs.getColumnIndex('status_raw')),
        dedup_key: rs.getString(rs.getColumnIndex('dedup_key')),
        note: rs.getString(rs.getColumnIndex('note')),
        is_transfer: rs.getLong(rs.getColumnIndex('is_transfer')),
        created_at: rs.getLong(rs.getColumnIndex('created_at'))
      });
    }
    rs.close();

    rs = await store.querySql(
      `SELECT id,occurred_at,from_account_id,to_account_id,amount_cents,fee_cents,kind,peer,note,dedup_key
       FROM transfer ORDER BY id`);
    while (rs.goToNextRow()) {
      file.transfers.push({
        id: rs.getLong(rs.getColumnIndex('id')),
        occurred_at: rs.getLong(rs.getColumnIndex('occurred_at')),
        from_account_id: rs.isColumnNull(rs.getColumnIndex('from_account_id')) ? null : rs.getLong(rs.getColumnIndex('from_account_id')),
        to_account_id: rs.isColumnNull(rs.getColumnIndex('to_account_id')) ? null : rs.getLong(rs.getColumnIndex('to_account_id')),
        amount_cents: rs.getLong(rs.getColumnIndex('amount_cents')),
        fee_cents: rs.getLong(rs.getColumnIndex('fee_cents')),
        kind: rs.getString(rs.getColumnIndex('kind')),
        peer: rs.getString(rs.getColumnIndex('peer')),
        note: rs.getString(rs.getColumnIndex('note')),
        dedup_key: rs.getString(rs.getColumnIndex('dedup_key'))
      });
    }
    rs.close();

    rs = await store.querySql(
      'SELECT id,period,account_id,balance_cents,market_value_cents,taken_at FROM snapshot ORDER BY id');
    while (rs.goToNextRow()) {
      file.snapshots.push({
        id: rs.getLong(rs.getColumnIndex('id')),
        period: rs.getString(rs.getColumnIndex('period')),
        account_id: rs.getLong(rs.getColumnIndex('account_id')),
        balance_cents: rs.getLong(rs.getColumnIndex('balance_cents')),
        market_value_cents: rs.getLong(rs.getColumnIndex('market_value_cents')),
        taken_at: rs.getLong(rs.getColumnIndex('taken_at'))
      });
    }
    rs.close();

    rs = await store.querySql(
      'SELECT id,account_id,anchor_at,balance_cents,note FROM balance_anchor ORDER BY id');
    while (rs.goToNextRow()) {
      file.anchors.push({
        id: rs.getLong(rs.getColumnIndex('id')),
        account_id: rs.getLong(rs.getColumnIndex('account_id')),
        anchor_at: rs.getLong(rs.getColumnIndex('anchor_at')),
        balance_cents: rs.getLong(rs.getColumnIndex('balance_cents')),
        note: rs.getString(rs.getColumnIndex('note'))
      });
    }
    rs.close();

    rs = await store.querySql(
      'SELECT id,category_id,period,limit_cents,alert_ratio FROM budget ORDER BY id');
    while (rs.goToNextRow()) {
      file.budgets.push({
        id: rs.getLong(rs.getColumnIndex('id')),
        category_id: rs.getLong(rs.getColumnIndex('category_id')),
        period: rs.getString(rs.getColumnIndex('period')),
        limit_cents: rs.getLong(rs.getColumnIndex('limit_cents')),
        alert_ratio: rs.getLong(rs.getColumnIndex('alert_ratio'))
      });
    }
    rs.close();

    // 自定义账户类型：内置的不备份（由 Schema 预置），自定义的跟着数据走
    const types: BkAccType[] = [];
    rs = await store.querySql(
      `SELECT code,name,color,is_liability,include_in_net_default,sort_order
       FROM account_type WHERE is_builtin=0 ORDER BY sort_order,id`);
    while (rs.goToNextRow()) {
      types.push({
        code: rs.getString(rs.getColumnIndex('code')),
        name: rs.getString(rs.getColumnIndex('name')),
        color: rs.getString(rs.getColumnIndex('color')),
        is_liability: rs.getLong(rs.getColumnIndex('is_liability')),
        include_in_net_default: rs.getLong(rs.getColumnIndex('include_in_net_default')),
        sort_order: rs.getLong(rs.getColumnIndex('sort_order'))
      });
    }
    rs.close();
    file.accountTypes = types;

    return JSON.stringify(file, null, 1);
  }

  /** 用备份文本整体替换现有数据 */
  static async restore(text: string): Promise<RestoreStat> {
    const data = JSON.parse(text) as BackupFile;
    if (data.app !== '个人资产') {
      throw new Error('这不是「个人资产」的备份文件');
    }
    const store = DBManager.getStore();
    const stat: RestoreStat = {
      accounts: data.accounts.length, categories: data.categories.length, txns: data.txns.length
    };

    await store.beginTransaction();
    try {
      await store.executeSql('DELETE FROM txn');
      await store.executeSql('DELETE FROM transfer');
      await store.executeSql('DELETE FROM snapshot');
      await store.executeSql('DELETE FROM balance_anchor');
      await store.executeSql('DELETE FROM budget');
      await store.executeSql('DELETE FROM account');
      await store.executeSql('DELETE FROM category');
      // 自定义类型整体替换；内置类型保留（可能被用户改过名字/颜色）
      await store.executeSql('DELETE FROM account_type WHERE is_builtin=0');
      const types: BkAccType[] = data.accountTypes === undefined ? [] : data.accountTypes;
      for (let i = 0; i < types.length; i++) {
        const t = types[i];
        await store.executeSql(
          `INSERT INTO account_type(code,name,color,is_liability,include_in_net_default,is_builtin,sort_order)
           VALUES(?,?,?,?,?,0,?)`,
          [t.code, t.name, t.color, t.is_liability, t.include_in_net_default, t.sort_order]);
      }

      for (let i = 0; i < data.accounts.length; i++) {
        const a = data.accounts[i];
        await store.executeSql(
          `INSERT INTO account(id,name,type,balance_cents,market_value_cents,is_liability,include_in_net,
             match_patterns,sort_order,owner_id,inactive) VALUES(?,?,?,?,?,?,?,?,?,?,?)`,
          [a.id, a.name, a.type, a.balance_cents, a.market_value_cents, a.is_liability, a.include_in_net,
            a.match_patterns, a.sort_order, a.owner_id, a.inactive]);
      }
      for (let i = 0; i < data.categories.length; i++) {
        const c = data.categories[i];
        await store.executeSql(
          'INSERT INTO category(id,name,parent_id,kind,sort_order) VALUES(?,?,?,?,?)',
          [c.id, c.name, c.parent_id, c.kind, c.sort_order]);
      }
      for (let i = 0; i < data.txns.length; i++) {
        const t = data.txns[i];
        await store.executeSql(
          `INSERT INTO txn(id,occurred_at,occurred_date,direction,amount_cents,discount_cents,category_id,
             account_id,peer,desc,source,order_no,merchant_no,status_raw,dedup_key,note,is_transfer,created_at)
           VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
          [t.id, t.occurred_at, t.occurred_date, t.direction, t.amount_cents, t.discount_cents,
            t.category_id, t.account_id, t.peer, t.desc, t.source, t.order_no, t.merchant_no,
            t.status_raw, t.dedup_key, t.note, t.is_transfer, t.created_at]);
      }
      for (let i = 0; i < data.transfers.length; i++) {
        const tr = data.transfers[i];
        await store.executeSql(
          `INSERT INTO transfer(id,occurred_at,from_account_id,to_account_id,amount_cents,fee_cents,
             kind,peer,note,dedup_key) VALUES(?,?,?,?,?,?,?,?,?,?)`,
          [tr.id, tr.occurred_at, tr.from_account_id, tr.to_account_id, tr.amount_cents,
            tr.fee_cents, tr.kind, tr.peer, tr.note, tr.dedup_key]);
      }
      for (let i = 0; i < data.snapshots.length; i++) {
        const s = data.snapshots[i];
        await store.executeSql(
          `INSERT INTO snapshot(id,period,account_id,balance_cents,market_value_cents,taken_at)
           VALUES(?,?,?,?,?,?)`,
          [s.id, s.period, s.account_id, s.balance_cents, s.market_value_cents, s.taken_at]);
      }
      for (let i = 0; i < data.anchors.length; i++) {
        const an = data.anchors[i];
        await store.executeSql(
          'INSERT INTO balance_anchor(id,account_id,anchor_at,balance_cents,note) VALUES(?,?,?,?,?)',
          [an.id, an.account_id, an.anchor_at, an.balance_cents, an.note]);
      }
      for (let i = 0; i < data.budgets.length; i++) {
        const b = data.budgets[i];
        await store.executeSql(
          'INSERT INTO budget(id,category_id,period,limit_cents,alert_ratio) VALUES(?,?,?,?,?)',
          [b.id, b.category_id, b.period, b.limit_cents, b.alert_ratio]);
      }
      await store.commit();
    } catch (err) {
      await store.rollBack();
      throw err as Error;
    }

    // 恢复后补分类与规则
    for (let i = 0; i < ENSURE_CATEGORIES.length; i++) {
      await store.executeSql(ENSURE_CATEGORIES[i]);
    }
    await DBManager.refreshRules(store);
    return stat;
  }

  /** 沙箱目录 */
  private static dirOf(ctx: common.Context): string {
    return `${ctx.filesDir}/backups`;
  }

  /** 写一份本地快照，返回文件名 */
  static async snapshotToDisk(ctx: common.Context): Promise<string> {
    const dir = BackupManager.dirOf(ctx);
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir, true);
    }
    const text = await BackupManager.buildText();
    const d = new Date();
    const stamp = `${d.getFullYear()}${(d.getMonth() + 1).toString().padStart(2, '0')}${d.getDate().toString().padStart(2, '0')}_` +
      `${d.getHours().toString().padStart(2, '0')}${d.getMinutes().toString().padStart(2, '0')}`;
    const name = `backup_${stamp}.json`;
    const path = `${dir}/${name}`;
    const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fs.writeSync(f.fd, text);
    fs.closeSync(f);
    BackupManager.trim(ctx, 7);
    return name;
  }

  /** 只保留最近 n 份（不算 before_restore 目录） */
  static trim(ctx: common.Context, keep: number): void {
    const list = BackupManager.list(ctx);
    const normal = list.filter((x: LocalBackup) => !x.name.startsWith('before_restore_'));
    const sorted = normal.sort((a: LocalBackup, b: LocalBackup) => b.mtime - a.mtime);
    if (sorted.length <= keep) {
      return;
    }
    for (let i = keep; i < sorted.length; i++) {
      try {
        fs.unlinkSync(`${BackupManager.dirOf(ctx)}/${sorted[i].name}`);
      } catch (err) {
        // 删不掉就算了，不影响主流程
      }
    }
  }

  /**
   * 恢复前先把当前数据存一份「反悔快照」，误点恢复也能退回来。
   * 单独命名，不参与上面 7 份的轮转，只保留最近 3 份。
   */
  static async snapshotBeforeRestore(ctx: common.Context): Promise<string> {
    const dir = BackupManager.dirOf(ctx);
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir, true);
    }
    const text = await BackupManager.buildText();
    const d = new Date();
    const p = (n: number): string => n.toString().padStart(2, '0');
    const stamp = `${d.getFullYear()}${p(d.getMonth() + 1)}${p(d.getDate())}_${p(d.getHours())}${p(d.getMinutes())}${p(d.getSeconds())}`;
    const name = `before_restore_${stamp}.json`;
    const f = fs.openSync(`${dir}/${name}`, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fs.writeSync(f.fd, text);
    fs.closeSync(f);

    const old = BackupManager.list(ctx)
      .filter((x: LocalBackup) => x.name.startsWith('before_restore_'))
      .sort((a: LocalBackup, b: LocalBackup) => b.mtime - a.mtime);
    for (let i = 3; i < old.length; i++) {
      try {
        fs.unlinkSync(`${dir}/${old[i].name}`);
      } catch (err) {
        // 忽略
      }
    }
    return name;
  }

  static list(ctx: common.Context): LocalBackup[] {
    const dir = BackupManager.dirOf(ctx);
    const out: LocalBackup[] = [];
    if (!fs.accessSync(dir)) {
      return out;
    }
    const files = fs.listFileSync(dir);
    for (let i = 0; i < files.length; i++) {
      const name = files[i];
      if (!name.endsWith('.json')) {
        continue;
      }
      const stat = fs.statSync(`${dir}/${name}`);
      out.push({ name: name, size: stat.size, mtime: stat.mtime * 1000 });
    }
    return out;
  }

  static readLocal(ctx: common.Context, name: string): string {
    return fs.readTextSync(`${BackupManager.dirOf(ctx)}/${name}`);
  }

  /** 启动时自动快照：一个自然日只留一份最新的 */
  static async autoSnapshot(ctx: common.Context): Promise<void> {
    try {
      const text = await BackupManager.buildText();
      const dir = BackupManager.dirOf(ctx);
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir, true);
      }
      const d = new Date();
      const day = `${d.getFullYear()}${(d.getMonth() + 1).toString().padStart(2, '0')}${d.getDate().toString().padStart(2, '0')}`;
      const name = `auto_${day}.json`;
      const path = `${dir}/${name}`;
      const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, text);
      fs.closeSync(f);
      BackupManager.trim(ctx, 7);
    } catch (err) {
      // 自动快照失败不阻断启动
    }
  }
}
