# 划词速释（SelectionExplain）

macOS 菜单栏小工具：用鼠标选中一个词或一句话，选区旁出现「复制 / 朗读 / 解释」小工具栏，点「解释」就流式显示一段简短介绍。
单次、无状态请求，不记历史、不开新会话；纯读取系统选区文字，不截图、不做 OCR。

## 目录结构

```
SelectionExplain/
├── Package.swift
├── Sources/SelectionExplain/
│   ├── main.swift                    入口（含 --selftest 命令行自检）
│   ├── AppDelegate.swift             菜单栏、全局鼠标监听、调度
│   ├── AXSelectionReader.swift       辅助功能读选区文字/位置，⌘C 剪贴板兜底
│   ├── PanelController.swift         选区旁的浮动工具栏 + 解释卡片（毛玻璃）
│   ├── LLMClient.swift               OpenAI 兼容接口的流式请求与错误处理
│   ├── Settings.swift                配置存取（UserDefaults）
│   ├── SettingsWindowController.swift 设置窗口
│   └── CLI.swift                     自检命令
├── Resources/Info.plist
├── build.sh                          一键编译 + 打包 + ad-hoc 签名
└── dist/SelectionExplain.app         编译产物（直接运行）
```

## 构建与运行

```bash
cd SelectionExplain
./build.sh                 # 生成 dist/SelectionExplain.app
open dist/SelectionExplain.app
```

应用常驻菜单栏（放大镜图标），不占 Dock。

## 首次使用

1. 启动后会自动弹出「设置」窗口。点「去授权」→ 系统设置 → 隐私与安全性 → 辅助功能 → 打开 **SelectionExplain（划词速释）** 的开关。
2. 在设置里填 API 配置（兼容 OpenAI `/chat/completions` 接口的服务都行），点「测试连接」确认可用后「保存」。

| 服务 | API 地址示例 | 模型示例 |
|---|---|---|
| DeepSeek（默认） | `https://api.deepseek.com` | `deepseek-chat`（不要用 reasoner 思考型模型，首字慢） |
| 豆包方舟 | `https://ark.cn-beijing.volces.com/api/v3` | 填方舟控制台里的模型 ID / 接入点 ID |
| 智谱 | `https://open.bigmodel.cn/api/paas/v4` | `glm-4-flash` 等非思考档 |
| OpenAI | `https://api.openai.com/v1` | `gpt-4o-mini` 等 |

3. 回到任意应用，用鼠标拖选或双击选词，松手后选区旁会出现小工具栏：
   - **复制**：把选中文字写入剪贴板
   - **朗读**：系统语音合成（中文 / 英文自动判断）
   - **解释**：在原位展开卡片，流式显示 2–4 句解释；内容过长可滚动，文字可选中复制
   - 点空白处、滚动、切换应用或按 Esc 收起

## 已知限制

- 仅支持 macOS 13 及以上；仅支持用鼠标划选（键盘 Shift+方向键选择不会触发）。
- 必须授予「辅助功能」权限，否则读不到任何应用的选区。
- 图片 / 视频里的字、扫描版 PDF 等选区不可选的场景不支持（一期不做截图 OCR）。
- 少数应用不暴露选区文字时，会用 ⌘C 兜底读剪贴板并还原；终端类应用（Terminal、iTerm2 等）已排除，避免误发中断信号。设置里可关闭兜底。
- **重新编译后需要重新勾选辅助功能权限**（ad-hoc 签名的应用每次改动签名都会变）；授权后若没立刻生效，退出重开一次应用。
- API Key 保存在本机 `~/Library/Preferences/com.sycamore.selectionexplain.plist`（未接 Keychain，自用够用）。
- 解释最多取选中内容前 160 字；超长段落只解释开头。

## 自检

```bash
# 验证配置和流式解析（走真实 API）
dist/SelectionExplain.app/Contents/MacOS/SelectionExplain --selftest
```

## 排查

| 现象 | 处理 |
|---|---|
| 划选后没有小工具栏 | 菜单栏图标 → 看「辅助功能权限」是否已授权；不放心就取消勾选再重新勾选，然后退出重开应用 |
| 点「解释」显示「还没有填写 API Key」 | 菜单栏 → 设置…，填 Key 并保存 |
| 显示接口报错 | 看报错文字；用设置里的「测试连接」确认地址、Key、模型名是否正确 |
| 某个应用划词没反应 | 该应用未通过辅助功能暴露选中文字，且不满足 ⌘C 兜底条件；可先在别处验证工具本身是否正常 |
