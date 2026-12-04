# DS Bot iOS unsigned prerelease 验收

## 当前补上的最后一批已知缺口

- 团队和生图使用本机 HTTP 流式有界读取。团队成功响应上限 8 MiB，生图 512 KiB；在解码前限制实际收到的字节，缺失或不准确的 Content-Length 不影响上限。错误响应只用状态码、不读取正文，不跟随重定向。超限停止读取并提示；团队保留已有消息和阅读位置。
- 团队历史还有第二层预算：最多 1,500 个显示项/12 MiB 累计 UTF-8 与元数据估算。它不是 iOS 进程总内存实测；达上限会保留现有记录并提示手动回到最新或去工作台。
- 离线 WebKit 预览若未能加载或 WebContent 退出，会回退到源码，不再只显示空白。关闭预览会停止加载并卸下委托；离线规则、脚本禁用和输入上限保持不变。
- main 分支上的 iOS Native IPA 流水线只有在编译、打包检查、运行时冒烟及模拟器 XCTest 全部通过后，才可发布 unsigned prerelease。仅包含 `[publish unsigned IPA]` 的 main 提交会触发公开 Release。Release 附 `candidate-verification.json`、IPA 报告、提交来源、iSH/Alpine 源材料、许可说明和 SHA-256 清单。凭证绑定仓库、提交、Actions run、精确 IPA 哈希、Bundle ID、版本与 build；它明确记录真机验收尚未执行。

## 何时下候选，何时替换正式自用包

**可下载试装：** 本轮 main 提交对应的 iOS Native IPA run 成功，Release 中 candidate proof 的提交号/run 与报告一致，IPA 哈希匹配 `SHA256SUMS.txt`。上一版成功 run 不是本轮证据。IPA 仍未签名，需要使用自己的签名身份侧载。

**可作为日常包：** 在自己的 iPhone 上完成以下检查。签名工具使用和现有安装相同的 App 身份（签名账号/团队和最终 Bundle ID）。安装前先确认有实际可打开的备份，保留旧包；备份并不意味着所有私密会话、凭据和设置都可恢复。签名工具若提示须卸载现有 App，不要为试装直接卸载。

| 检查 | 建议通过标准 |
|---|---|
| 安装与数据 | 能原地覆盖；原历史仍在；冷启动和切后台回来无崩溃。 |
| 主会话与审批 | 可流式回复、停止、断线重试；插话断线后不自动重发；免审批没有空占位；需要人审的卡片仍可明确批准或拒绝。 |
| 团队、文件与生图 | 翻历史时新消息不抢位置；标注和离线预览能打开、退出；升级保留有效配置，重启显示真实生效状态。 |

对个人使用，重点是在目标 iPhone 实测同身份覆盖；公开 prerelease 仅表示自动化和模拟器门禁通过，不代表真机验收或稳定发行。原先 DSH 核心崩溃的根因仍需对应真机日志；本次资源边界修复不代表已定位该崩溃。

实现参考：[Apple Foundation 的异步流式字节 API](https://developer.apple.com/documentation/foundation/urlsession/bytes%28for%3Adelegate%3A%29?changes=latest_minor+re_3)。
