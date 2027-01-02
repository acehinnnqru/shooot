# Shooot 仓库协作约定

## 合并

- 用户说“合并”时，通过 GitHub Pull Request（PR）完成远端合并。用户明确要求仅本地合并或只创建 PR 时，按指定范围执行。合并请求本身不授权发布。
- 使用 SSH 推送独立工作分支，创建或复用对应的 PR。禁止从本地直接向 `dev` 或 `main` 推送提交来绕过 PR。
- 合并前核对目标分支，等所需的检查和审批通过，使用 **Create a merge commit** 保留提交历史。确认 PR 状态为 `MERGED` 且目标分支包含合并提交后，回复 PR 链接、目标分支和合并提交 SHA。受阻时说明具体原因并附上已有的 PR 链接。

### 日常改动

- 功能、常规修复、重构、文档和 CI 改动都合入 `dev`，合并后结束。每个发布周期共用一个临时 `dev`。工作分支从最新的远端 `dev` 创建，若尚无 `dev` 则从最新的远端 `main` 创建。
- [本地验证](docs/DEVELOPMENT.md#validation)后，开 PR 前再次检查远端。若 `dev` 仍不存在，从最新的远端 `main` [仅在分支不存在时创建](docs/DEVELOPMENT.md#topic-pull-requests)。若其他工作区抢先创建，复用现有分支。不得重置或变基共享的 `dev`，也不得因创建失败改投 `main`。
- 明确指定 `--base dev`，直接创建非草稿 PR。[CI](.github/workflows/ci.yml) 只在草稿转为 **Ready for review** 或手动触发时运行。日常 PR 默认不触发 CI，按需手动运行。

### 发布和紧急修复

- 只有用户要求发布正式版（`dev` → `main`）或紧急修复已发布版本（`hotfix/*` → `main`）时才以 `main` 为目标。先开草稿 PR，再标记 **Ready for review** 触发 CI。若头提交变化，转回草稿再标记就绪，等待新提交的检查通过。
- 两个渠道都从 `main` 手动运行 [Bump version and release](docs/RELEASING.md#release-workflow)。发布请求未明确渠道或需要的版本增量时先确认。工作流须先展示并校验版本变更和提交信息，再创建该次版本提交和标签。
- 测试版选择 `test`。确认远端 `dev` 存在且包含最新的 `main`，审查将要打标签的代码，尤其是分发工作流和脚本。只有测试标签指向版本提交，保留 `dev`，不合入 `main`。
- 正式版先处理所有指向 `dev` 的未完成 PR，暂停新建和合并日常 PR，直至 `stable` 版本提交进入 `main`。合入通过检查的 `dev` 后确认 GitHub 已删除该分支。若仍存在且没有未关闭的 PR 指向它，使用已合入的头提交 SHA 作为租约删除，保留已有新提交的分支。下一次日常 PR 再创建 `dev`。
- 紧急修复从最新的远端 `main` 创建 `hotfix/*`，仅包含本次修复。测试周期外发布补丁时选择 `stable` 和 `patch`，测试周期内将修复纳入当前版本。若 `dev` 存在，通过非草稿 PR 将更新后的 `main` 合回 `dev`，否则无需创建。
