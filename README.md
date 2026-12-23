# 个人资产 · 鸿蒙记账 App

![Release](https://img.shields.io/github/v/release/nfhd2007/personalasset?label=release)
![Platform](https://img.shields.io/badge/platform-HarmonyOS-000000)
![API](https://img.shields.io/badge/API-26-1f6feb)
![License](https://img.shields.io/badge/license-MITNC--1.0-blue)

一个只跑在自己手机里的 HarmonyOS 记账应用。数据落在设备端的关系型数据库，不联网、不上传、没有账号，也没有广告和会员墙。

做它的原因很具体：市面上顺手的记账 App，要么先让你注册登录再谈同步，要么开屏就是广告，要么把「导入支付宝/微信账单」圈进付费功能。账单导入本该是记账的基础，不该是收费项。于是按自己的用法写了一个：账单从官方导出文件导入，截图和聊天记录里的账单用本机 OCR 认，实在没有记录的场合手动记一笔。

功能不多，但每条链路都跑得通：手动记账、账单导入与去重、OCR 识别、账户与净资产曲线、分类预算、周期账单、备份恢复。没有云，也就没有服务器成本和第二份数据副本——换手机靠导出的 JSON 文件搬。

> 下面的截图跑在一份**编造的演示账本**上（4 个账户、18 笔流水），卡号尾号、金额、商户全是假的。仓库里不含任何真实账务数据。

---

## 下载安装

不想编译、只想装上用：[Releases](https://github.com/nfhd2007/personalasset/releases) 里有签好名的 `personalasset-v1.0.3.hap`（约 903 KB）。

HarmonyOS 不像 Android 那样允许双击 APK 侧载，安装包必须走调试通道，两步：

1. 手机进开发者模式（「设置 → 关于手机」连点版本号七次），再到「系统和更新 → 开发人员选项」里打开「USB 调试」或「无线调试」
2. 电脑上用 DevEco Studio 自带的 `hdc`（`sdk/default/openharmony/toolchains/` 下）安装：

```bash
# USB 连接
hdc install -r personalasset-v1.0.3.hap

# 无线调试：先连一次，手机屏幕上点「允许」
hdc tconn <手机IP>:<端口>
hdc install -r personalasset-v1.0.3.hap
```

实测环境：HarmonyOS 6.0（API 26）· 华为 Mate 80 Pro · `hdc install -r` 覆盖安装，原有账本数据完整保留。

通用要求：`compatibleSdkVersion` 是 `26.0.0`，即需要 HarmonyOS 6.0 及以上的真机，更低的系统装不上；模拟器没做适配。

---

## 界面

首页：净资产、30 天迷你曲线、本月收支、预算进度、账单识别、快速记账都在一屏。

<p align="center">
  <img src="https://cdn.jsdelivr.net/gh/nfhd2007/personalasset@main/docs/screenshots/01-home.jpg" width="228" />
  <img src="https://cdn.jsdelivr.net/gh/nfhd2007/personalasset@main/docs/screenshots/02-txns.jpg" width="228" />
  <img src="https://cdn.jsdelivr.net/gh/nfhd2007/personalasset@main/docs/screenshots/03-analysis.jpg" width="228" />
</p>
<p align="center">
  <sub>首页 · 流水（筛选/搜索）· 收支分析（占比 + 环比）</sub>
</p>

<p align="center">
  <img src="https://cdn.jsdelivr.net/gh/nfhd2007/personalasset@main/docs/screenshots/04-assets.jpg" width="228" />
  <img src="https://cdn.jsdelivr.net/gh/nfhd2007/personalasset@main/docs/screenshots/05-networth.jpg" width="228" />
  <img src="https://cdn.jsdelivr.net/gh/nfhd2007/personalasset@main/docs/screenshots/06-budget.jpg" width="228" />
</p>
<p align="center">
  <sub>资产总览（资产负债分组）· 净值曲线（30/90/全部）· 分类预算（额度 + 上月对比）</sub>
</p>

<p align="center">
  <img src="https://cdn.jsdelivr.net/gh/nfhd2007/personalasset@main/docs/screenshots/07-backup.jpg" width="228" />
</p>
<p align="center">
  <sub>备份与恢复：一键覆盖、本机快照、从 JSON 恢复</sub>
</p>

---

## 功能

- **记一笔**：金额、分类、账户、备注，支持支出/收入切换，记账时间可改（默认此刻，补记旧账可挑到账单上的那秒），首页卡片常驻
- **账单导入**：解析支付宝 CSV、微信 XLSX，自动去重、自动分类；与已手动记过的同一笔自动合并，不会多算一次
- **OCR 识别**：从相册/文件/剪贴板取图，本机识别账单金额与商户，不经服务器
- **账户体系**：银行卡、电子钱包、投资理财、定期存款等类型，支持负数负债
- **净资产曲线**：按日快照，30 天 / 90 天 / 全部，区间最高最低、区间涨跌
- **分类预算**：月度总预算 + 单分类额度，含年度预算与历史曲线
- **周期账单**：房租、订阅等，到期提醒，一键生成流水
- **收支分析**：环形占比图、分类排行、环比
- **桌面卡片**：2×2 服务卡片，显示净资产与本月收支
- **备份恢复**：JSON 全量导出、沙箱自动快照、从文件恢复
- **自动记账**：粘贴/分享账单文本后自动解析入库

---

## 技术栈

| 项 | 版本 |
| --- | --- |
| 语言 | ArkTS（TypeScript 超集） |
| 平台 | HarmonyOS |
| SDK | API 26（`targetSdkVersion` / `compatibleSdkVersion` 均为 26.0.0） |
| IDE | DevEco Studio 26.0 |
| 构建 | hvigor |
| 存储 | `@ohos.data.relationalStore`（SQLite） |
| 识别 | `@ohos.ai.ocr`（textRecognition，本机能力） |

---

## 目录结构

```
PersonalAsset/
├── AppScope/                    # 应用级配置与图标
│   ├── app.json5                # bundleName / versionCode / versionName / icon
│   └── resources/base/media/    # 分层图标（background + foreground）
├── entry/
│   ├── module.json5             # ability、权限、卡片配置
│   └── src/main/
│       ├── ets/
│       │   ├── data/            # 数据层
│       │   │   ├── Schema.ets        # 建表语句与版本迁移
│       │   │   ├── DBManager.ets     # 数据库单例、事务、偏好
│       │   │   ├── Models.ets        # 实体定义
│       │   │   ├── Importer.ets      # 导入调度与去重
│       │   │   ├── AliBillParser.ets # 支付宝 CSV 解析
│       │   │   ├── WxBillParser.ets  # 微信 XLSX 解析
│       │   │   ├── XlsxReader.ets    # 轻量 xlsx 读取（无三方依赖）
│       │   │   ├── AutoBook.ets      # 自动分类规则引擎
│       │   │   ├── QuickCapture.ets  # 分享/粘贴入口
│       │   │   ├── ShareInbox.ets    # 跨应用分享收件箱
│       │   │   ├── Backup.ets        # 快照与恢复
│       │   │   └── TextUtil.ets
│       │   ├── pages/           # 页面
│       │   │   ├── Index.ets         # 首页（净值、预算、记一笔、识别）
│       │   │   ├── Txns.ets          # 流水列表（筛选、搜索）
│       │   │   ├── TxnEdit.ets       # 新增/编辑
│       │   │   ├── Assets.ets        # 资产总览与账户管理
│       │   │   ├── NetWorth.ets      # 净值曲线
│       │   │   ├── Analysis.ets      # 收支分析
│       │   │   ├── Budget.ets        # 月度/年度预算
│       │   │   ├── BudgetHistory.ets
│       │   │   ├── Recurring.ets     # 周期账单
│       │   │   ├── Import.ets        # 账单导入
│       │   │   ├── AutoCapture.ets   # OCR 识别
│       │   │   ├── AutoBook.ets      # 自动记账
│       │   │   ├── AutoRules.ets
│       │   │   ├── Transfer.ets      # 账户间转账
│       │   │   ├── Backup.ets        # 备份与恢复
│       │   │   ├── Manage.ets        # 分类/账户管理
│       │   │   └── Review.ets
│       │   ├── entryability/    # 主 Ability
│       │   ├── entryformability/# 桌面卡片 Ability
│       │   └── widget/pages/    # 卡片 UI
│       └── resources/           # 字符串、图标、路由表
├── build-profile.json5          # 产品配置（签名信息不在此）
├── docs/screenshots/            # 演示账本的界面截图
├── docs/01-数据模型定稿.md      # 完整设计文档：逐字段、迁移、规则、导入解析（脱敏版）
└── hvigorfile.ts
```

---

## 数据模型

SQLite，10 张表：

| 表 | 作用 | 关键字段 |
| --- | --- | --- |
| `account` | 账户 | `name`、`type`、`balance`、`in_net_worth` |
| `account_type` | 账户类型字典 | `name`、`builtin` |
| `category` | 分类 | `name`、`kind`（支出/收入）、`budget` |
| `txn` | 流水 | `amount`、`occurred_date`、`category_id`、`account_id`、`note`、`source` |
| `transfer` | 账户间转账 | `from_account`、`to_account`、`amount` |
| `snapshot` | 每日净值快照 | `date`、`net_worth` |
| `balance_anchor` | 账户余额锚点 | `account_id`、`date`、`balance` |
| `budget` | 预算 | `year`、`month`、`category_id`、`amount` |
| `recurring` | 周期账单 | `title`、`amount`、`day_of_month`、`next_date` |
| `pref` / `rule` / `auto_rule` | 偏好、分类规则、自动记账规则 | — |

几个设计取舍：

- **账户余额不靠累加算**，而是「锚点 + 锚点之后的流水」。这样手改余额不会让历史全乱，也为导入对账留了口子。
- **转账不进 `txn`**，单开 `transfer` 表。它不计收入也不计支出，混进流水会污染分析。
- **快照按天存**，曲线直接读表，不在渲染时遍历全量流水。

想在别人的机器上重建一份同样的表结构和业务规则，看 [`docs/01-数据模型定稿.md`](docs/01-数据模型定稿.md)——920 行的设计文档，逐字段写清类型与语义，附迁移策略、16 条分类规则、支付宝/微信账单的格式嗅探细节。那份文档从作者的实账本反写而来，公开前已脱敏（尾号、学校、余额都改过）。

---

## 快速开始

想跑源码，五分钟能起来：

1. **装环境**：DevEco Studio 26.0，安装时勾上 HarmonyOS SDK API 26
2. **拉代码**：

```bash
git clone https://github.com/nfhd2007/personalasset.git
```

3. **打开并同步**：DevEco Studio → Open → 选 `personalasset` 目录，等右下角 Sync 跑完
4. **配签名**（装真机才需要）：File → Project Structure → Signing Configs，登录华为账号后勾选 `Automatically generate signature`，证书和 Profile 由 IDE 代申请
5. **运行**：手机 USB 连电脑并授权调试，工具栏选 `entry` 和目标设备，点 Run

不想用 IDE 也可以命令行出包（`hvigorw` 在 `DevEco Studio/tools/hvigor/bin/` 下）：

```bash
# debug
hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon

# release（未签名）
hvigorw assembleHap --mode module -p product=default -p buildMode=release --no-daemon
```

产物在 `entry/build/default/outputs/default/`。

### 关于签名

仓库**不含**任何签名材料。你需要自己申请：

1. 在 HarmonyOS 开发者中心创建 APP ID（包名自定，记得改 `AppScope/app.json5` 的 `bundleName`）
2. 用 `keytool` 生成密钥库与 CSR，上传换发布证书
3. 创建 Profile（自用选「指定设备发布」，上架选「发布」）
4. 用 `hap-sign-tool` 签名：

```bash
java -jar hap-sign-tool.jar sign-app \
  -keyAlias <别名> -signAlg SHA256withECDSA -mode localSign \
  -appCertFile <证书.cer> -profileFile <Profile.p7b> \
  -inFile <未签名.hap> -keystoreFile <密钥库.p12> \
  -keyPwd <密码> -keystorePwd <密码> -outFile <签名后.hap>
```

注意：hvigor 的 `build-profile.json5` 不接受明文密码（会报 `00303116`，要求 32 位以上的加密串），只有 DevEco 图形界面能生成那串。命令行场景下不要写 `signingConfigs`，改用上面的工具单独签名。

---

## 踩过的坑（省你几天）

1. **鸿蒙有两处图标**。`AppScope/app.json5` 的 `icon` 指分层图标（1024 前景+背景），`entry/module.json5` 里 Ability 的 `icon` 指 `startIcon`（152×152）。**这台机器的桌面只认 `startIcon`**，只改分层图标桌面纹丝不动，改 startIcon 立刻生效。两处都改才稳。
2. **keytool 不认中文路径**。密钥库放 `D:\项目\签名\` 会报找不到文件，换英文目录。
3. **`aa force-stop com.ohos.sceneboard` 会失败**（10106402，常驻进程），`kill -9` 也不行。改图标后桌面缓存只能重启手机清。
4. **`uitest uiInput inputText` 无效**，要输入文字得用 `keyEvent` 或直接改数据。
5. **`uitest uiInput keyEvent Back` 连按会退到后台**，导航用坐标点。
6. **微信账单是 xlsx 不是 csv**，且表头前有若干说明行，解析要先定位真正的表头行。
7. **支付宝 CSV 是 GBK 编码**，直接按 UTF-8 读会乱码。

---

## 已知限制

这些是明确没做到或做不好的地方，用之前先看清楚。

- **默认不联网，但声明了网络权限**。`module.json5` 保留了 `ohos.permission.INTERNET`，对应一个可选的云端解析接口——只有在「识别」设置里手动填了接口地址和密钥并切到云端引擎才会发请求。不动这个开关，识别全程走系统本机 OCR，不产生任何网络流量。不放心可以把这条权限删掉重新编译。
- **没有云同步**。换手机、卸载重装，只能靠事先导出的 JSON 备份手动恢复。卸载前没备份，数据就没了。
- **去重是精确匹配**。优先用订单号；没有订单号的账单按「来源 + 时间 + 金额 + 对方 + 说明」比对。另外，同一账户、同一方向、同一金额、时间相差 3 分钟以内的流水，无论来自手动录入、OCR 还是账单导入，都当作同一笔合并（导入时计入「与已记的合并」）。所以两种情况会误判：同一天同一秒、金额对方都相同的两笔真实消费会被当成重复跳过；3 分钟内在同一账户刷了两笔一模一样的金额，也会被并成一条——要分开记，把其中一笔的记账时间改成实际时间即可。
- **OCR 识别率不稳定**。依赖系统 `textRecognition`，打印小票好使，手写、褶皱、截图压缩过的图明显掉链子。识别出来的金额**一律需要人工确认**，不要闭眼保存。
- **只支持人民币**。金额以「分」为整数存储，没有多币种，没有汇率。
- **只支持 API 26 及以上**（HarmonyOS 6）。没有 Android、iOS、网页版。
- **桌面卡片不是实时刷新**。由系统调度，改完账目要等下一次刷新或点一下卡片。
- **周期账单提醒依赖本地通知**。应用被系统清理或长期未打开时，提醒可能延迟。
- **分类靠关键词规则**。没命中规则的商户会进「未分类」，需要手动加规则或手工归类。
- **备份文件是明文 JSON**。没有加密、没有密码，导出后谁拿到谁都能看。别往微信群里发。
- **不支持多设备**。两台手机各记各的，无法合并，后恢复的那份会覆盖前一份。
- **没有单元测试**。所有验证都是真机手动走一遍，改代码后请自己回归。

---

## 和同类项目的区别

GitHub 上鸿蒙记账 App 已有二三十个（搜 `harmonyos 记账` 约 30 个、`arkts 记账` 约 21 个），多数停在「记一笔 + 列表 + 饼图」的课程作业水平。同类不少，差别在取舍。

**本项目多做的几件事：**

- **账单格式导入**。支付宝 CSV（GBK 编码）和微信 XLSX（表头前有说明行）都能直接解析，自动去重、自动分类。同类项目绝大多数只支持手动录入。
- **识别不联网**。OCR 走 `@ohos.ai.ocr` 本机能力，图片和账目不出设备。有的同类接了云端大模型 API，效果好但要填 Key、要联网、账目会上传。
- **账户余额用「锚点 + 流水」算**，不是把流水累加。手改余额不会让历史全乱，导入对账也有入口。
- **周期账单和桌面卡片**。房租订阅这类固定支出设一次，到期提醒、一键生成；2×2 服务卡片直接显示净值和本月收支。这两项在同类里少见。

**同类做得比我好的：**

- **语音记账、复式分录**（一张图多笔识别、借贷平衡），我没做。
- **有网页版**，能先在浏览器里用；我只有鸿蒙端。
- **有单元测试和 CI**，badge 挂在 README 上；我这个项目全靠真机手动验证。
- **README 里写「已知限制」**，把自己的短板列清楚。这一点我认可，正在补。

**适合谁**：想在鸿蒙上学一套完整的数据层设计（RDB + 锚点算法 + 导入解析），或者想直接拿一个能用的本地记账 App 改用。不适合想看 AI 大模型集成的人——这个项目刻意不联网。

---

## 许可

代码部分采用 MITNC-1.0（MIT + NO CLAUDE）协议，见 [LICENSE](LICENSE)。

## 免责

纯本地工具，不构成任何投资或理财建议。数据丢失风险自负，重要账务请自行备份。

