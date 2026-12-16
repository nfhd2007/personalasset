import { DBManager } from './DBManager';
import { AccountRow, CategoryRow, Direction, ParsedTxn, TxnSource } from './Models';

interface RuleRow {
  pattern: string;
  field: string;
  categoryId: number;
  priority: number;
}

/** 一次导入的结果，给 UI 展示 */
export interface ImportStat {
  total: number;          // 账单里识别到的行数
  inserted: number;       // 实际入库
  duplicated: number;     // 重复跳过
  merged: number;         // 与手动/识别记过的同一笔合并，没重复入账
  closed: number;         // 关闭/失败跳过
  neutral: number;        // 中性交易（零钱通存取、提现等）跳过
  incomeCents: number;    // 本次入库的收入
  expenseCents: number;   // 本次入库的支出
  pending: number;        // 没匹配到分类，等人工归类
  unknownAccount: number; // 没匹配到账户
}

/**
 * 导入编排：账户识别 → 分类规则 → 去重 → 落库 → 余额联动。
 */
export class Importer {
  static async run(txns: ParsedTxn[]): Promise<ImportStat> {
    const stat: ImportStat = {
      total: txns.length, inserted: 0, duplicated: 0, merged: 0, closed: 0, neutral: 0,
      incomeCents: 0, expenseCents: 0, pending: 0, unknownAccount: 0
    };

    const store = DBManager.getStore();
    const accounts: AccountRow[] = await DBManager.listAccounts();
    const categories: CategoryRow[] = await DBManager.listCategories();
    const rules: RuleRow[] = await Importer.loadRules();

    const zhuanId = Importer.categoryIdOf(categories, '转给他人');
    const zhuanInId = Importer.categoryIdOf(categories, '转账收入');

    await store.beginTransaction();
    try {
      // 导入前先记下现有最大 id：后面判重只跟「导入前就存在的账」比，
      // 免得同一张账单里两笔同额交易互相吃掉。
      const baselineId = await DBManager.maxTxnId();
      for (let i = 0; i < txns.length; i++) {
        const t = txns[i];
        if (t.statusRaw.indexOf('关闭') >= 0 || t.statusRaw.indexOf('失败') >= 0) {
          stat.closed++;
          continue;
        }
        if (t.direction !== Direction.IN && t.direction !== Direction.OUT) {
          stat.neutral++;
          continue;
        }
        if (t.amountCents <= 0) {
          stat.neutral++;
          continue;
        }

        const dedupKey = Importer.dedupKeyOf(t);
        const rs = await store.querySql('SELECT id FROM txn WHERE dedup_key = ?', [dedupKey]);
        const exists = rs.rowCount > 0;
        rs.close();
        if (exists) {
          stat.duplicated++;
          continue;
        }

        const accountId = Importer.matchAccount(accounts, t);
        if (accountId === 0) {
          stat.unknownAccount++;
        }

        // 账单里的同一笔，平时可能已经手动记过（或识别过）。
        // 按「同方向 + 同金额 + 同账户 + 时间在 3 分钟内」认作同一笔，
        // 只把单号补到原记录上，不再插一行，免得收支和余额被算两次。
        const twin = await DBManager.findDupTxn(t.direction, t.amountCents, accountId,
          t.occurredAt, 180000, baselineId);
        if (twin > 0) {
          if (t.orderNo !== '') {
            await store.executeSql(
              `UPDATE txn SET order_no=?,merchant_no=?,status_raw=?
                 WHERE id=? AND (order_no IS NULL OR order_no='')`,
              [t.orderNo, t.merchantNo, t.statusRaw, twin]);
          }
          stat.merged++;
          continue;
        }

        const categoryId = Importer.pickCategory(rules, categories, t, zhuanId, zhuanInId);
        if (categoryId === 0) {
          stat.pending++;
        }

        await store.executeSql(
          `INSERT INTO txn(occurred_at,occurred_date,direction,amount_cents,discount_cents,
            category_id,account_id,peer,desc,source,order_no,merchant_no,status_raw,
            dedup_key,note,is_transfer,created_at)
           VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
          [t.occurredAt, DBManager.formatDate(t.occurredAt), t.direction, t.amountCents,
            t.discountCents, categoryId > 0 ? categoryId : null, accountId > 0 ? accountId : null,
            t.peer, t.desc, t.source, t.orderNo, t.merchantNo, t.statusRaw,
            dedupKey, t.note, 0, Date.now()]
        );

        if (accountId > 0) {
          const signed = t.direction === Direction.IN ? t.amountCents : -t.amountCents;
          await store.executeSql(
            'UPDATE account SET balance_cents = balance_cents + ? WHERE id = ?', [signed, accountId]);
        }

        stat.inserted++;
        if (t.direction === Direction.IN) {
          stat.incomeCents += t.amountCents;
        } else {
          stat.expenseCents += t.amountCents;
        }
      }
      await store.commit();
    } catch (err) {
      await store.rollBack();
      throw err as Error;
    }
    return stat;
  }

  private static async loadRules(): Promise<RuleRow[]> {
    const store = DBManager.getStore();
    const rs = await store.querySql(
      'SELECT pattern,field,category_id,priority FROM rule ORDER BY priority ASC');
    const list: RuleRow[] = [];
    while (rs.goToNextRow()) {
      const row: RuleRow = {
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

  private static categoryIdOf(categories: CategoryRow[], name: string): number {
    for (let i = 0; i < categories.length; i++) {
      if (categories[i].name === name) {
        return categories[i].id;
      }
    }
    return 0;
  }

  /** 去重键：有单号用单号，没有就用时间+金额+对方 */
  private static dedupKeyOf(t: ParsedTxn): string {
    if (t.orderNo !== '') {
      return `${t.source}:${t.orderNo}`;
    }
    return `${t.source}:${t.occurredAt}:${t.amountCents}:${t.peer}:${t.desc}`;
  }

  /**
   * 账户识别：按 match_patterns 命中，取「命中最长的那个」，
   * 这样「零钱通」不会被「零钱」抢走；识别不到就退回该渠道的默认钱包。
   */
  private static matchAccount(accounts: AccountRow[], t: ParsedTxn): number {
    let bestId = 0;
    let bestLen = 0;
    const hay = `${t.channelRaw}|${t.peer}`;
    for (let i = 0; i < accounts.length; i++) {
      const acc = accounts[i];
      if (acc.matchPatterns === '') {
        continue;
      }
      const pats = acc.matchPatterns.split('|');
      for (let j = 0; j < pats.length; j++) {
        const p = pats[j].trim();
        if (p !== '' && hay.indexOf(p) >= 0 && p.length > bestLen) {
          bestLen = p.length;
          bestId = acc.id;
        }
      }
    }
    if (bestId > 0) {
      return bestId;
    }
    const fallbackName = t.source === TxnSource.WECHAT ? '微信零钱' : '支付宝余额';
    for (let i = 0; i < accounts.length; i++) {
      if (accounts[i].name === fallbackName) {
        return accounts[i].id;
      }
    }
    return 0;
  }

  /**
   * 分类：先判「转给他人」（用户已拍板算支出、单列分类），
   * 再走关键字规则，都没有就留空等人工归类。
   */
  private static pickCategory(rules: RuleRow[], categories: CategoryRow[],
    t: ParsedTxn, zhuanId: number, zhuanInId: number): number {
    if (zhuanInId > 0 && t.direction === Direction.IN) {
      const isTransferIn = t.wxType.indexOf('转账') >= 0
        || t.desc.indexOf('转账') >= 0 || t.peer.indexOf('转账') >= 0;
      if (isTransferIn) {
        return zhuanInId;
      }
    }
    if (t.direction === Direction.OUT && zhuanId > 0) {
      const isTransfer = t.wxType.indexOf('转账') >= 0
        || t.desc.indexOf('转账') >= 0 || t.peer.indexOf('转账') >= 0;
      if (isTransfer) {
        return zhuanId;
      }
    }
    for (let i = 0; i < rules.length; i++) {
      const rule = rules[i];
      const pats = rule.pattern.split('|');
      for (let j = 0; j < pats.length; j++) {
        const p = pats[j].trim();
        if (p === '') {
          continue;
        }
        const inPeer = t.peer.indexOf(p) >= 0;
        const inDesc = t.desc.indexOf(p) >= 0;
        let hit = false;
        if (rule.field === 'peer') {
          hit = inPeer;
        } else if (rule.field === 'desc') {
          hit = inDesc;
        } else {
          hit = inPeer || inDesc;
        }
        if (hit) {
          return rule.categoryId;
        }
      }
    }
    // 收入类没命中规则的，默认归到红包收入之外的「其他」不适用，这里交给人
    return 0;
  }
}
