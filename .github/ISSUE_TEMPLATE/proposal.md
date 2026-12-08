name: 方案设计
about: 新需求/重构的设计稿（brainstorming 产出后由协调席同步）
labels: proposal
body:
  - type: textarea
    id: background
    attributes:
      label: 背景
      description: 为什么做这件事
    validations:
      required: true
  - type: textarea
    id: goals
    attributes:
      label: 目标 / 反目标
      description: 要达成什么；明确不做什么
    validations:
      required: true
  - type: textarea
    id: decisions
    attributes:
      label: 决策点（待拍板）
      description: 编号选项 + 推荐倾向
  - type: textarea
    id: design
    attributes:
      label: 设计正文
      description: 架构 / 协议面 / 数据流 / 落点文件；完整设计稿链接 docs/superpowers/specs/
    validations:
      required: true
  - type: textarea
    id: scope
    attributes:
      label: 影响面
      description: 涉及域（macos / windows / shared）与文件
