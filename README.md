# Quick Check

Quick Check 是一个 macOS 菜单栏查词、翻译和提示词编辑工具。点菜单栏里的文字放大镜图标，即可输入单词、短语或整段文字。按 Esc 或点回原应用可收起浮窗。

- **离线查词**支持中英、中日双向查询，以及英文常见变形的原形回查。可选的 WordNet 补充详细英文释义和例句。
- **本地翻译**沿用自动语言方向。默认外语译成简体中文，中文译成英文，也可临时指定目标语言。整段文字可按回车交给 macOS 翻译，首用时可能需要下载语包。
- **提示词优化**将口述或草稿整理成能直接交给 AI 的委托，可组合启用方法与知识，保留原话和可展开的参考。切换界面时继续处理。默认本地，按需使用 LocalAiMux、其他兼容接口或已登录的 Codex。
- **AI 翻译**从结果下方主动发起。可配置兼容 Chat Completions 的接口，按 Base URL 获取模型列表，也可导入 LocalAiMux 配置。
- **AI 回复**根据诉求和补充信息起草可复制的外语邮件或消息，使用同一 AI 接口。

[macOS 安装、更新与使用指南](mac/README.md) · [词库来源与许可](mac/Resources/DICTIONARY_LICENSE.md)

[提示词设置与资料维护](PROMPT_GUIDE.md) · [开发交接](CURRENT_HANDOFF.md)

## 后续计划

- [实施与验收计划](IMPLEMENTATION_PLAN.md)
- [截图翻译方案与验收清单](SCREENSHOT_TRANSLATION_TODO.md)

本版仅交付 macOS。代码采用 Apache 2.0 许可，词库数据按各自的许可分发。
