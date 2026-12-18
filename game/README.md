# WALL_OF_VALOR 시제품 (Godot 4.6)

핵심 루프(계절 진행 → 정찰 → 준비 → 전투 → 카드 선택)만 돌아가는 첫 시제품입니다. 그래픽 없이 버튼과 글자로만 되어 있습니다.

## 실행

1. [Godot 4.6](https://godotengine.org/download)을 설치합니다 (표준판, .NET판 아님).
2. Godot에서 **가져오기** → 이 `game/` 폴더의 `project.godot`를 엽니다.
3. F5로 실행합니다.

## 난이도

오른쪽 아래에서 초급·중급·고급을 고르고 **새 게임**을 누릅니다. 처음 켜면 중급입니다. 난이도별 수치는 `data/balance.json`의 `difficulties`에 있으며, 각 난이도는 중급과 다른 값만 적습니다.

## 조작

| 영역 | 버튼 | 하는 일 |
|------|------|---------|
| 시간 | 하루 진행 / 다음 사건까지 진행 / 다음 계절까지 건너뛰기 | 날짜를 넘깁니다. 보고·소문·침공이 오면 멈춥니다. |
| 정찰 | 방향 선택, 정찰병 1명 보내기 / 2명 합동 정찰 | 왕복 정찰. 2명이면 합동 정찰입니다. 정찰 막사를 먼저 지어야 합니다. |
| 준비 | 성벽 보수, 성벽 대보수, 보병/궁수/기병 5명 고용, 병력 훈련, 병종별 5명 해산 | 공사 줄과 병력 줄이 따로 돌아갑니다. |
| 시설 | 시설 선택, 건설 / 업그레이드, 마을 확장, 축제 열기 | 건설 줄을 씁니다. 목록에 마우스를 올리면 효과가 보입니다. |
| 전투 | 전투 시작 | 침공일에 자동 계산됩니다. 그 전에 손패 카드를 쓸 수 있습니다. |
| 카드 | 팩에서 1장 선택, 사용, 판매, 필드에서 제거 | 전투 후 3장 중 1장을 고릅니다. |

## 구조

```
data/        balance.json(수치), cards.json(68장), enemies.json(28종), facilities.json(시설 16종)
scripts/core 게임 규칙 (UI와 분리, 화면 없이 실행 가능)
  run_state.gd         한 판의 상태와 하루 진행
  invasion_planner.gd  30년 침공 일정 생성
  scouting.gd          합동 정찰 규칙
  battle.gd            전투 계산
  card_pack.gd         카드팩 뽑기, 카드 풀 검사
  difficulty.gd        난이도 수치 적용
scripts/ui/main.gd     화면 (코드로 만든 임시 UI)
tests/                 자동 테스트, 봇, 승률 시뮬레이션
```

수치는 모두 `data/balance.json`에 있어 코드를 고치지 않고 조정할 수 있습니다.

## 테스트

```bash
godot --headless --path game -s tests/test_runner.gd
```

```bash
godot --headless --path game -s tests/ui_smoke_test.gd
```

```bash
godot --headless --path game -s tests/balance_sim.gd -- 50
```

`test_runner`는 데이터 표, 침공 일정, 정찰, 카드팩 규칙, 난이도 설정과 단순 봇의 30년 플레이를 검사합니다. `balance_sim`은 봇이 난이도마다 정한 판 수만큼 플레이해서 승률을 보여줍니다. 수치를 시험할 때는 `-- 50 hard '{"battle": {"enemy_unit_power": 13}}'`처럼 한 난이도의 값을 바꿔 돌릴 수 있습니다. `ui_smoke_test`는 화면 버튼을 자동으로 눌러 전투 8번까지 진행합니다.

## 아직 없는 것

외성, 음유시인, 참모 대화, 후방 지원, 충돌·협공 이벤트, 카드 풀 고르기 화면, 해금, 전투 중 배치.
