# 参与 TokenNotch

欢迎提交问题、建议和 Pull Request。尤其希望了解：哪些官方来源有稳定的额度或逐时用量接口，哪些余额格式尚不能自动识别，以及不同屏幕和刘海形状上的显示问题。

## 提交问题

1. 先搜索已有 Issue。
2. 说明 macOS 版本、TokenNotch 版本、数据来源，以及复现步骤、预期和实际结果。
3. 截图和日志请先去除 API Key、账号、会话内容和私人接口地址。不要把 `~/Library/Application Support/TokenNotch/`、`~/.codex/` 或 `~/.claude/` 原样上传。

## 提交修改

在独立分支修改，运行 `swift run TokenNotchTestRunner`；涉及界面时请实际运行应用检查。PR 请说明改动、验证方法和数据来源。若新增服务商接入，请附官方接口文档，明确凭据权限、刷新频率及其能否提供历史 Token 记录。不要从其他客户端提取密钥。

项目遵循 [MIT License](LICENSE)。
