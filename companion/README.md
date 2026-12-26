# 틈뷰 컴패니언 (PC)

Codex·Claude Code가 승인을 물어볼 때, PC 화면 대신 책상 위 틈뷰
패널에서 승인·거부를 누르게 하는 작은 스크립트입니다. 파이썬
표준 라이브러리만 쓰므로 Windows·macOS·Linux에서 그대로 돕니다.

## 원리

```
채팅(여러 개 가능) ─ PermissionRequest 훅 ─ 컴패니언 프로세스
                                              │  POST /approval
                                              ▼
                                    틈뷰 AI 상태 카드 (승인 큐)
                                              │  승인/거부/PC에서 탭
                                              ▼
                                    컴패니언 → 훅 반환 → 에이전트 계속
```

- 채팅마다 훅 프로세스가 따로 뜨고, 요청마다 id·토큰·포트가
  다릅니다. 폰은 모든 채팅의 요청을 **하나의 큐**로 모아 오래된
  순으로 보여주고, 어느 세션의 요청인지 이름으로 구분합니다.
  큐가 여러 건이면 `승인 1/3 · 다음: 그리글 작업`처럼 표시되고
  "다음 요청"으로 넘겨볼 수 있습니다. 새 요청이 와도 읽던 요청을
  빼앗지 않습니다.
- **승인은 두 번 눌러야** 전송됩니다(오탭 방지). 거부는 한 번,
  "PC에서"를 누르면 즉시 PC 프롬프트로 돌아갑니다.
- **항상 허용은 없습니다.** 요청마다 따로 답하고, 에이전트 설정의
  거부 규칙은 폰 승인보다 우선합니다.
- 답이 없으면(기본 110초) 요청을 거두고 PC 프롬프트가 뜹니다.
  폰이 꺼져 있거나 닿지 않아도 마찬가지입니다. 자동 승인은
  어떤 경우에도 없습니다.
- 결정 콜백이 PC 방화벽에 막히면 컴패니언이 폰에 폴링해서
  결정을 읽어갑니다. 첫 결정이 이기고, 재전송으로 뒤집히지
  않습니다.
- ChatGPT 웹·앱 일반 대화에는 승인 지점이 없어 대상이 아닙니다.
  Codex·Claude Code 같은 에이전트 도구의 승인만 해당합니다.

## 준비

1. 틈뷰 패널에 **AI 상태** 카드를 추가하고 눌러서 휴대폰 주소와
   페어링 코드를 확인합니다.
2. PC와 폰이 같은 Wi-Fi에 있어야 합니다. 수신기는 카드가 화면
   (일반·대기 패널)에 있을 때만 열립니다. 잠금 상태에서는 카드가
   가려지고 승인도 누를 수 없습니다.

## 데모로 먼저 확인

```bash
python teumview_companion.py demo \
  --phone http://<휴대폰 주소>:8765 --code <페어링 코드> \
  --session "데모" --detail "git push origin main"
```

폰에 승인 요청이 뜨고, 누른 결과가 터미널에 JSON으로 찍히면
연결된 것입니다.

## 훅 연결

환경 변수로 주소·코드를 넣어두면 설정이 짧아집니다.

```bash
export TEUMVIEW_PHONE=http://<휴대폰 주소>:8765
export TEUMVIEW_CODE=<페어링 코드>
```

### Claude Code — `~/.claude/settings.json`

```json
{
  "hooks": {
    "PermissionRequest": [
      {
        "matcher": "*",
        "hooks": [
          {
            "type": "command",
            "command": "python /path/to/teumview_companion.py hook --session \"내 작업\"",
            "timeout": 130
          }
        ]
      }
    ]
  }
}
```

### Codex — `~/.codex/hooks.json`

```json
{
  "hooks": {
    "PermissionRequest": [
      {
        "matcher": "*",
        "hooks": [
          {
            "type": "command",
            "command": "python /path/to/teumview_companion.py hook --session \"내 작업\"",
            "timeout": 130
          }
        ]
      }
    ]
  }
}
```

- 훅 `timeout`은 컴패니언 대기 시간(기본 110초)보다 길게 잡으세요.
  짧으면 폰에서 누르기 전에 훅이 죽고 PC 프롬프트로 돌아갑니다.
- `--session`을 채팅·프로젝트마다 다르게 주면 큐에서 구분됩니다.
  생략하면 작업 폴더 이름이 쓰입니다.
- 훅 스키마는 도구 버전에 따라 바뀔 수 있습니다. 연결이 안 되면
  각 도구의 공식 훅 문서를 먼저 확인하세요.

## 세션 상태 보내기 (선택)

작업 중·완료 같은 상태를 카드에 띄우고 싶으면:

```bash
python teumview_companion.py status --session "내 작업" --state working
python teumview_companion.py status --session "내 작업" --state done
```

## 보안 메모

- 페어링 코드를 아는 같은 Wi-Fi 기기만 요청을 보낼 수 있습니다.
- 결정 콜백 주소는 요청을 보낸 PC의 주소와 같아야만 폰이
  받아들입니다. 다른 주소로 결정을 보내게 만들 수 없습니다.
- 요청·결정은 폰과 PC 사이에서만 오가고, 폰에 저장된 큐는
  백업에 포함되지 않습니다.
- 그래도 승인 패널은 "명령 실행 버튼"입니다. 페어링 코드를
  공유하지 말고, 공용 Wi-Fi에서는 쓰지 마세요.
