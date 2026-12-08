# superpowers — 设计稿与实施计划

- 设计稿存 `specs/`，命名 `YYYY-MM-DD-<主题>-design.md`
- 实施计划存 `plans/`，命名 `YYYY-MM-DD-<主题>.md`
- 方案正文（设计稿/计划要点）由协调席同步到 GitHub issue，协作者看 issue
  即知全貌
- 评审或执行中发现设计问题，修正后必须回写设计稿

## 执行席交接提示词模板

### 派工提示词（协调席 → 执行席）

````text
任务目标：<一句话目标>
分支名：feature/<描述>（从 origin/main 拉出）
落点文件：<文件路径清单>
验收命令：<命令 + 预期结果>
推送要求：完成后推送到 Gitee（git@gitee.com:folowind/airlane.git），只推本分支
参考资料：docs/superpowers/specs/<设计稿>、ai-spec/protocol.md
````

### 回执提示词（执行席 → 协调席）

````text
分支名：feature/<描述>（已推 Gitee）
完成态：<已完成/部分完成 + 说明>
验证证据：<验收命令 + 实际输出摘要>
遗留点：<无 / 待办清单>
````

回执后由协调席 `git fetch gitee` 拉分支评审，评审通过走合流双发。
