name: Bug
about: 缺陷报告与修复跟踪
labels: bug
body:
  - type: textarea
    id: symptom
    attributes:
      label: 现象
    validations:
      required: true
  - type: textarea
    id: repro
    attributes:
      label: 复现步骤
  - type: textarea
    id: root-cause
    attributes:
      label: 根因（file:line）
      description: 修复前先定位根因，列证据
  - type: textarea
    id: fix
    attributes:
      label: 修复方案
