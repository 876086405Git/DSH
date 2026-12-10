简述这个插件的用途、适配的 DSH Go 主机模式（本机引擎 / 远程主机 / Web）以及本次变更内容（新上架 / 升级版本 / 补充分类标签）：

- [ ] 本次 PR 只增加或修改**一个** `plugins/*.json`（非 scoped 用 `<包名>.json`，scoped 用 `@scope__name.json`）
- [ ] `version` 为 npm 已公开发布的精确版本号（不含 `^` / `~` / `latest`），且包内含 OSI 开源许可证与有效 `dsh.bundle.patch`
- [ ] `title` / `summary` 含英文 `en`（建议附中文 `zh`），语言键全小写（如 `zh`、`en`）
- [ ] 已从 10 个一级分类中选择最贴切的 `category`，并建议补充 1–4 个受控 `tags`（及可选 `keywords`）
- [ ] 未填写 `tier`、`risk`、`integrity` 或审核结果（均由维护者策略与自动扫描生成）
- [ ] 已运行本地单文件预检：`node scripts/check.mjs plugins/<你的文件>.json`（可选但推荐）
- [ ] 如需 DSH Go 原生适配，已按 README 在包内声明并实现 `package.json.dshGo`（v1）

> 自动检查发现的风险特征不代表插件有恶意；检查通过并自动合并后，约 10–20 分钟同步至 App 插件市场（在 App 市场页下拉可立即刷新）。
