#ifndef TRACEFORGE_SHIFT_H
#define TRACEFORGE_SHIFT_H
#include <stdint.h>

/* 手勢辨識器接收與內容無關的事件分類。 */
enum shift_input { PRESS, RELEASE, INTERRUPT, OTHER_KEY, ESC_OR_TAB };

/* 一個視窗的連按進度。 */
struct shift_sequence {
    unsigned stage;     /* 連續符合的按放次數。 */
    uint32_t last;      /* 上一階段的 Windows 毫秒時間。 */
    int guarded;        /* 其他按鍵後的防誤觸時段。 */
};

/* 只在第二次放開時回傳 1，時間為 Windows 訊息毫秒數。 */
static int shift_step(struct shift_sequence *sequence, enum shift_input input, uint32_t time)
{
    uint32_t elapsed = time - sequence->last;
    if (input == OTHER_KEY || input == ESC_OR_TAB) {
        sequence->guarded = input == OTHER_KEY;
        sequence->last = time;
        sequence->stage = 0;
        return 0;
    }
    int expired = elapsed > 300;
    if (sequence->stage == 2 && expired && input == PRESS)
        sequence->stage = 0;
    if (input == INTERRUPT || (sequence->guarded && elapsed < 100)
        || (sequence->stage && expired)
        || input != (sequence->stage % 2 ? RELEASE : PRESS)) {
        sequence->stage = 0;
        return 0;
    }
    sequence->guarded = 0;
    sequence->last = time;
    sequence->stage = (sequence->stage + 1) % 4;
    return sequence->stage == 0;
}
#endif
