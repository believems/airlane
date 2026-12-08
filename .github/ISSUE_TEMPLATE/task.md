name: 实施任务
about: 实施计划落地任务（由协调席派发、执行席认领）
labels: task
body:
  - type: textarea
    id: source
    attributes:
      label: 来源
      description: 设计稿/方案 issue 编号
    validations:
      required: true
  - type: textarea
    id: branch
    attributes:
      label: 分支名
      description: feature/<描述> 等
    validations:
      required: true
  - type: textarea
    id: steps
    attributes:
      label: 任务序列
      description: 文件级落点与顺序
    validations:
      required: true
  - type: textarea
    id: acceptance
    attributes:
      label: 验收标准
      description: 命令 + 预期结果；Windows 域注明「待 Windows 环境回执」
    validations:
      required: true
  - type: textarea
    id: status
    attributes:
      label: 执行状态
      description: 待派发 / 执行中 / 已回执 / 已合流
