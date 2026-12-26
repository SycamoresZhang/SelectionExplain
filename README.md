# 划词速释 · SelectionExplain

一个 macOS 菜单栏小工具：**用鼠标选中一个词或一句话，松手后在选区旁边弹出小工具栏，点「解释」就流式显示一句话介绍。**

不用复制、不用切到 AI 对话窗口，也不占用任何上下文——每次都是单次、无状态请求，只查你选中的那一段。

## 它能做什么

- **划词即用**：拖选或双击选词，选区旁出现「复制 / 朗读 / 解释」小工具栏，毛玻璃圆角外观贴合系统风格。
- **一秒出结果**：走兼容 OpenAI 的流式接口，配轻量快模型（如豆包 `Doubao-Seed-2.0-mini`）首字 0.3–0.5 秒。
- **纯文本读取，不截图、不做 OCR**：通过 macOS 辅助功能（Accessibility）读取选中文字和选区位置，速度快、无图像开销。
- **零上下文负担**：不记历史、不开会话，只解释当前选中的词/句（最长取前 160 字）。
- **日常百搭**：学习时遇到没见过的概念、看代码时不懂的符号/术语、生活里不认识的词。
- **朗读 & 复制**：朗读走系统语音合成（中/英文自动判断），复制写入剪贴板。

## 系统要求

- macOS 13 及以上
- 需授予「辅助功能」权限
- 一个兼容 OpenAI `/chat/completions` 格式的 API（见下方配置表，自行填 Key）

## 构建与安装

```bash
git clone https://github.com/SycamoresZhang/SelectionExplain.git
cd SelectionExplain
./build.sh                 # 生成 dist/SelectionExplain.app
open dist/SelectionExplain.app

# 或者直接安装到「应用程序」并启动
./build.sh --install
```

应用常驻菜单栏（放大镜图标），不占 Dock。

## 配置 API

启动后会自动弹出「设置」窗口，填三项点「测试连接」→ 保存：

| 服务 | API 地址 | 模型示例 |
|---|---|---|
| 豆包 · 火山方舟 | `https://ark.cn-beijing.volces.com/api/v3` | `doubao-seed-2-0-mini-260428`（新用户每模型 50 万 tokens 免费额度） |
| 智谱 | `https://open.bigmodel.cn/api/paas/v4` | `glm-4.5-flash` 等 Flash 免费模型 |
| DeepSeek | `https://api.deepseek.com` | `deepseek-chat`（不要用 reasoner 思考模型，首字慢） |
| OpenAI | `https://api.openai.com/v1` | `gpt-4o-mini` 等 |

> 想快就选「轻量 / Flash / lite / mini」这类模型。应用对 `bigmodel.cn` 和 `volces.com` 的接口会自动带上 `thinking: disabled`，关闭深度思考以避免首字延迟。

## 使用

1. 首次启动：在设置窗口点「去授权」→ 系统设置 → 隐私与安全性 → 辅助功能 → 打开 **SelectionExplain（划词速释）** 的开关。
2. 回到任意应用，用鼠标拖选或双击选词，松手后选区旁出现工具栏：
   - **复制**：把选中文字写入剪贴板
   - **朗读**：系统朗读选中内容
   - **解释**：在原位展开卡片，流式显示 2–4 句中文解释；内容过长可滚动，文字可选中复制
3. 点空白处、滚动、切换应用或按 `Esc` 收起。

## 隐私说明

- 仅在本机读取选中文字，**不截图、不做 OCR、不上传任何屏幕内容**。
- 选中的文字会发给**你自己配置的** API 服务用于生成解释。
- API Key 只保存在本机 `~/Library/Preferences/com.sycamore.selectionexplain.plist`，不随仓库分发。
- 少数应用不通过辅助功能暴露选区文字时，会用 `⌘C` 读剪贴板兜底并还原原剪贴板内容；终端类应用（Terminal、iTerm2、Warp、Ghostty、Alacritty、Kitty、Hyper、Rio）已排除，避免误发中断信号。设置里可关闭兜底。

## 工作原理

```
鼠标松开 ──▶ 全局事件监听（左键松开后等待 0.12s）
          ──▶ AXSelectionReader：辅助功能读取焦点元素选区文字 + 选区屏幕矩形
                （读不到文字时按需 ⌘C 剪贴板兜底）
          ──▶ PanelController：在选区旁显示 NSPanel + NSVisualEffectView 毛玻璃工具栏
点「解释」 ──▶ LLMClient：POST /chat/completions（stream=true）解析 SSE 增量
          ──▶ 卡片内 NSTextView 流式追加，高度自适应
```

## 目录结构

```
SelectionExplain/
├── Package.swift
├── Sources/SelectionExplain/
│   ├── main.swift                    入口（含 --selftest 命令行自检）
│   ├── AppDelegate.swift             菜单栏、全局鼠标监听、调度
│   ├── AXSelectionReader.swift       辅助功能读选区文字/位置，⌘C 剪贴板兜底
│   ├── PanelController.swift         选区旁的浮动工具栏 + 解释卡片（毛玻璃）
│   ├── LLMClient.swift               OpenAI 兼容接口的流式请求、重试与错误处理
│   ├── Settings.swift                配置存取（UserDefaults）
│   ├── SettingsWindowController.swift 设置窗口
│   └── CLI.swift                     自检命令
├── Resources/Info.plist
└── build.sh                          一键编译 + 打包 + ad-hoc 签名
```

## 自检

```bash
dist/SelectionExplain.app/Contents/MacOS/SelectionExplain --selftest
```

会读取本机配置，真实调用一次流式接口并打印返回内容。

## 已知限制

- 仅支持 macOS 13 及以上；仅支持用鼠标划选（键盘 `Shift`+方向键选择不会触发）。
- 必须授予「辅助功能」权限，否则读不到任何应用的选区。
- 图片 / 视频里的字、扫描版 PDF 等选区不可选的场景不支持（不做截图 OCR）。
- **重新编译后需要重新勾选辅助功能权限**（ad-hoc 签名的应用每次改动签名都会变）；授权后若没立刻生效，退出重开一次应用。
- 解释最多取选中内容前 160 字；超长段落只解释开头。
- 弹窗位置基于选区矩形，少数应用拿不到选区矩形时会退回到鼠标位置。

## 排查

| 现象 | 处理 |
|---|---|
| 划选后没有小工具栏 | 菜单栏图标 → 看「辅助功能权限」是否已授权；不放心就取消勾选再重新勾选，然后退出重开应用 |
| 点「解释」显示「还没有填写 API Key」 | 菜单栏 → 设置…，填 Key 并保存 |
| 显示接口报错 | 看报错文字；用设置里的「测试连接」确认地址、Key、模型名是否正确 |
| 某个应用划词没反应 | 该应用未通过辅助功能暴露选中文字，且不满足 ⌘C 兜底条件；可先在别处验证工具本身是否正常 |
| 首字很慢 | 确认选的是轻量/Flash 模型；思考型模型首字会慢很多 |

## License

[MIT](./LICENSE)
