# Token 日课

菜单栏里的 Token 用量统计。只读本机会话文件，不读账号。唯一的联网是从 models.dev 下载公开的模型价格表，可以关掉。

## 安装

需要 Apple 芯片和 macOS 26 以上。从 Releases 下载 `TokenDaily-版本号.zip`，解压后把「Token 日课」放进「应用程序」再打开。

应用没有经过 Apple 公证，第一次打开会被拦下。到「系统设置 → 隐私与安全性」点「仍要打开」。

## 从源码构建

需要 Xcode 命令行工具。

```bash
./scripts/build.sh
```

生成 `dist/Token 日课.app`。

## 发版

提交好全部改动后运行，会跑测试、构建、打标签、推送并创建 GitHub Release：

```bash
./scripts/release.sh 1.1.0 "这一版改了什么"
```

## 数据来源

| 客户端 | 读取位置 | 去重依据 |
|---|---|---|
| Claude Code | `~/.claude/projects` | 消息 id。同一请求会写多行，取最后的完整用量 |
| Codex | `~/.codex/sessions`、`archived_sessions` | response id。9 月 3 日以前的旧文件用累计计数器 |
| Antigravity | `~/.gemini/antigravity`、`antigravity-cli` 的 `conversations` | response id |
| dsh | `~/.dsh/sessions` | 消息 id |
| opencode | `~/.local/share/opencode/opencode.db` | 消息 id，新旧两代表合并 |
| 补录：已删除的会话、WorkBuddy | `~/.cc-switch/cc-switch.db` 的每日账本 | 按日期、客户端、模型比较，只补缺少的部分 |

- **总量** = 输出 + 新输入 + 缓存写入 + 缓存读取。思考已含在输出里。
- Codex 和 dsh 记录的缓存写入始终是 0，Antigravity 没有这一项。
- Antigravity 的数据库没有公开格式，字段含义是从真实文件推出来的（见 `Antigravity.swift` 开头）。它改版后这里最可能需要跟着改。
- 补录只从 cc-switch 取 Claude Code、Codex 和 WorkBuddy，而且只在它某天的请求数比会话文件多时才补差额，最近两天不补。补录没有项目和时段。opencode 不补，因为实测 cc-switch 某天的请求数会是 opencode 自己记录的十倍，找不到依据。
- Claude Code 有些请求只存下了回复的开头（没有 `stop_reason`），输出数偏低。应用只标出数量，不估算。
- 会话标题取自客户端自己的记录：Claude Code、dsh、opencode 在会话里，Codex 在 `~/.codex/session_index.jsonl`，Antigravity 在 `conversation_summaries.db`。没有标题的显示开始时间。
- 会话：子代理算在发起它的对话里。活跃时长：有请求发生的 5 分钟时段之和。
- 金额是按 API 公开价折算，不是实际花费。每次请求单独计价，长上下文用对应档位；Claude 的 1 小时缓存写入按新输入价的 2 倍。厂商自己的价格优先，厂商没列的用多数转售商的价格，都没有就标「无价格」。历史用量也按当前价格算。
- 项目按会话启动时所在的文件夹归类，工作树并回原项目。

## 隐私

主程序运行在 macOS 沙盒里，没有网络权限，系统会拒绝它的任何连接。沙盒只放行上表的位置，而且是只读（见 `Resources/TokenDaily.entitlements`）。
价格由另一个独立沙盒里的小程序 `PriceService.xpc` 下载：它能联网但读不到任何会话文件，接口也不接受参数，所以会话内容没有途径传出去。每 6 小时最多更新一次。
自己的索引只存数字、文件夹路径、模型名、工具名和会话标题（Antigravity 没起名的会话用开场白的前 80 个字），不存其他对话内容，位于 `~/Library/Containers/local.token-daily`。客户端清理旧会话后，已统计的历史仍然保留。

## 核对数字

`scripts/verify.py` 用另一套代码重新数一遍 Token、请求、金额、会话、活跃时长和工具调用，并逐项比对。用法写在文件开头。

其他开关：`--stats` 直接打开统计窗口，`--panel` 在普通窗口里打开菜单栏面板，`--snapshot` 导出界面图片。
