#include <stdio.h>
#include "table.h"

int main(void) {
    const char csv[] = "city,count\nBogotá,34\n";
    table_options options = TABLE_OPTIONS(TABLE_JSONL);
    table_result result;
    int status = table_convert_v1(&options, csv, sizeof csv - 1, &result);
    FILE *stream = status ? stderr : stdout;
    if (result.len && fwrite(result.data, 1, result.len, stream) != result.len)
        status = 1;
    table_free_v1(&result);
    return status;
}
