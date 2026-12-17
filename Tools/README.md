# YEOYU 장기 관찰

기본 설치와 분리한 개발용 측정 도구입니다. 앱과 다른 프로세스의 실행 방식을 변경하지 않습니다. YEOYU를 실행한 Mac에서만 사용하세요. 별도 계정과 네트워크가 필요 없습니다.

```sh
/usr/bin/python3 -IB Tools/field_watch.py sample
/usr/bin/python3 -IB Tools/field_watch.py report
/usr/bin/python3 -IB Tools/field_watch.py hourly
```

`sample`은 한 번 측정하고 종료합니다. 일정한 간격으로 사용할 경우 1분 간격을 권합니다. `report`는 이 Mac의 최근 30일 일별 합계를 읽습니다. 파일은 사용자 전용 `~/Library/Application Support/YEOYU Field/totals.json`입니다. 부팅과 마지막 이벤트를 구분하는 해시, 마지막 검사 시각과 카운터는 중복 집계 방지에만 사용합니다. 명령, 폴더, 프로젝트, PID, 대화, 작업별 원문은 저장하지 않습니다. 이 도구는 다른 사용자나 기기의 자료를 모으지 않습니다.

`hourly`는 현재 시간을 포함해 최근 72시간의 집계를 현지 시각과 UTC 오프셋으로 표시합니다. 관측이 없던 시간은 생략합니다. 기존 일별 기록은 유지하고 시간별 집계는 갱신 후부터 기록합니다. 시각 경계에 걸친 변화는 측정한 시각에 포함됩니다. 보류 건수는 도구 응답 수이며, 사용자가 중단한 작업 수를 뜻하지 않습니다.

| 지표 | 해석 |
| --- | --- |
| samples, live, protected, disabled | 전체 측정 횟수, 15초 이내에 기록된 장부가 있는 횟수, 조절이 켜진 횟수와 꺼진 횟수 |
| unobserved, baselines | 확인할 자료가 없는 횟수와 누적 수치를 제외한 시작점 수. 재부팅이나 150초 넘는 공백 뒤에 새로 시작합니다. |
| claude_allows, claude_holds 등 | 도구별 허용 및 보류 응답 증가량. 같은 명령도 재시도할 수 있으므로 작업 수나 성공률을 뜻하지 않습니다. |
| reason_* | 최근 기록에서 찾은 보류 사유. 표시된 첫 번째 분류를 셉니다. |
| rapid_reversal, rapid_repeat | Claude 셸의 허용 직후 보류, 또는 연속 보류 사이가 0.4초 미만인 경우. 서로 다른 작업이 겹쳐도 발생하므로 재현해야 합니다. |
| claude_recheck_allows, claude_recheck_holds | Claude가 자동으로 여유를 다시 확인한 뒤 최종 허용하거나 보류한 응답입니다. 전체 허용·보류에 이미 들어가므로 더하지 않습니다. |
| repeated_claude_holds | 이전 연결에서 같은 호스트와 사유로 짧게 반복된 보류 응답을 별도로 센 값입니다. 이 항목을 지원하는 빌드에서만 나타납니다. |
| history_gaps | 마지막으로 처리한 이벤트가 최근 48건에서 사라진 횟수. 사유나 짧은 간격의 중복 징후가 누락될 수 있습니다. |
| critical, swap_active, cpu_over_90, no_capacity | 메모리 위험, 스왑 변화, CPU 90% 이상, 활성 상태에서 신규 배정 여유가 없는 표본 수 |
| recovering, adjusting | 메모리 회복 확인 중이거나 우선순위를 낮춘 작업이 있었던 표본 수 |
| ended | 우선순위 조절 중 종료된 작업 수 |
| lowered, restored, failures | 우선순위 하향, 복구, 실패 횟수의 증가량. 작업이 종료되면 별도 복구가 필요하지 않을 수 있습니다. |

숫자가 0인 일별 항목은 생략합니다. 잠자기, 로그아웃, 앱 종료 중의 빈 시간과 측정 사이의 짧은 과부하를 정상 가동 시간에 포함하지 마세요. 보류가 많으면 압력 수치와 누락을 함께 살피고 임시 HOME의 합성 이벤트로 재현하세요. 테스트는 `python3 -IB Tests/field_watch.py`로 실행합니다.
