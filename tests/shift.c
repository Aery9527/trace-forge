/* code-mereology-leaf: native/sd-leaf-shift.md */
#include <stdio.h>
#include "../native/shift.h"

/* 單次驗證只有指定的最後一次放開能觸發。 */
static int check(const char *events, const uint32_t *times, int expected)
{
    struct shift_sequence sequence = {0};
    int success = 1;
    for (int i = 0; events[i]; ++i) {
        enum shift_input input;
        switch (events[i]) {
        case 'D': input = PRESS; break;
        case 'U': input = RELEASE; break;
        case 'K': input = OTHER_KEY; break;
        case 'E': input = ESC_OR_TAB; break;
        default: input = INTERRUPT; break;
        }
        int actual = shift_step(&sequence, input, times ? times[i] : (uint32_t)i);
        if (actual != ((expected >> i) & 1))
            success = 0;
    }
    printf("%s %s\n", success ? "OK" : "FAIL", events);
    return !success;
}

/* 位元遮罩的最低位代表第一個事件。 */
int main(void)
{
    int failed = 0;
    failed += check("DUDU", (uint32_t[]){0,300,600,900}, 8);
    failed += check("DUDU", (uint32_t[]){0,301,302,303}, 0);
    failed += check("DUDU", (uint32_t[]){0,1,302,303}, 0);
    failed += check("DUDU", (uint32_t[]){0,1,2,303}, 0);
    failed += check("DUDUDU", (uint32_t[]){0,50,1000,1050,1120,1170}, 32);
    failed += check("DUDUDU", (uint32_t[]){0,1,302,303,304,305}, 32);
    failed += check("DUDU", (uint32_t[]){UINT32_MAX-10,0,5,10}, 8);
    failed += check("KDUDU", (uint32_t[]){1,100,101,102,103}, 0);
    failed += check("KDUDU", (uint32_t[]){1,101,102,103,104}, 16);
    failed += check("EDUDU", NULL, 16);
    failed += check("DUDUDUDU", NULL, 136);
    failed += check("DUXDU", NULL, 0);
    failed += check("DXUDU", NULL, 0);
    failed += check("DUDXU", NULL, 0);
    failed += check("DUKDU", NULL, 0);
    failed += check("DKUDKU", NULL, 0);
    failed += check("DDUUDU", NULL, 0);
    failed += check("DUDDU", NULL, 0);
    failed += check("DUDDUUDUDU", NULL, 512);
    return failed;
}
