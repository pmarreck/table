/* Independent consumer. The only project files on its build path are the
 * installed header and shared object. Keep checks enabled in optimized builds. */
#ifdef NDEBUG
#undef NDEBUG
#endif
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "table.h"

#define BYTES(literal) (literal), (sizeof(literal) - 1)
static const char sample[] = "city,count\nBogotá,34\n東京,12\n";

static table_result run(table_options options, const void *bytes, size_t size) {
    table_result result;
    int code = table_convert_v1(&options, bytes, size, &result);
    if (code && result.len) fwrite(result.data, 1, result.len, stderr);
    assert(code == 0);
    return result;
}

static void expect(table_result result, const void *bytes, size_t size) {
    assert(result.len == size && !memcmp(result.data, bytes, size));
}

static void reject(table_options options, const void *bytes, size_t size) {
    table_result result;
    assert(table_convert_v1(&options, bytes, size, &result) != 0);
    assert(result.data && result.len && result.rows == 0);
    table_free_v1(&result);
    assert(!result.data && !result.len);
    table_free_v1(&result);
}

static void routes(void) {
    const uint32_t formats[] = {TABLE_CSV, TABLE_TSV, TABLE_MARKDOWN, TABLE_ASCII,
        TABLE_ANSI, TABLE_IR, TABLE_JSONL, TABLE_HTML};
    const size_t count = sizeof formats / sizeof *formats;
    for (size_t i = 0; i < count; ++i) {
        table_options first = TABLE_OPTIONS(formats[i]);
        table_result source = run(first, BYTES(sample));
        assert(source.source == TABLE_CSV && source.rows == 2 && source.columns == 2);
        for (size_t j = 0; j < count; ++j) {
            table_options options = TABLE_OPTIONS(formats[j]);
            options.flags |= TABLE_ALLOW_LOSSY;
            table_result output = run(options, source.data, source.len);
            assert(output.source == formats[i] && !output.warnings);
            options.to = TABLE_CSV;
            table_result round_trip = run(options, output.data, output.len);
            assert(round_trip.source == formats[j]);
            expect(round_trip, BYTES(sample));
            table_free_v1(&output);
            table_free_v1(&round_trip);
        }
        table_free_v1(&source);
    }
}

int main(void) {
    routes();
    table_options options = TABLE_OPTIONS(TABLE_TSV);
    table_result bytes = run(options, BYTES("key,value\nA,a\0b\n"));
    expect(bytes, BYTES("key\tvalue\nA\ta\0b\n"));
    table_free_v1(&bytes);

    options.to = TABLE_NDJSON;
    options.flags |= TABLE_ARRAYS | TABLE_EMPTY_TO_NULL;
    table_result json = run(options, BYTES("name,score\nSam,\n"));
    expect(json, BYTES("[\"name\",\"score\"]\n[\"Sam\",null]\n"));
    table_free_v1(&json);
    options.flags |= TABLE_KEYS;
    reject(options, BYTES(sample));

    options = (table_options)TABLE_OPTIONS(TABLE_IR);
    table_result ir = run(options, BYTES("<table style=\"color:#f80\"><tr><td>OK</td></tr></table>"));
    assert(ir.len > 3 && !memcmp(ir.data, "\034T2", 3));
    options.to = TABLE_CSV;
    table_result csv = run(options, ir.data, ir.len);
    assert(csv.warnings == TABLE_COLOR_DISCARDED);
    table_free_v1(&ir);
    expect(csv, BYTES("OK\n"));
    table_free_v1(&csv);

    const table_column col = {0, 12, TABLE_ALIGN_RIGHT, TABLE_INHERIT};
    options.to = TABLE_ASCII;
    options.columns = &col;
    options.column_count = 1;
    table_result box = run(options, BYTES(sample));
    options = (table_options)TABLE_OPTIONS(TABLE_CSV);
    reject(options, box.data, box.len);
    options.flags |= TABLE_ALLOW_LOSSY;
    csv = run(options, box.data, box.len);
    expect(csv, BYTES(sample));
    table_free_v1(&box);
    table_free_v1(&csv);
    reject(options, NULL, 1);
    reject(options, BYTES("a,b\nc\n"));
    reject(options, BYTES("\xff"));
    options.column_count = 1;
    reject(options, BYTES(sample));
    options = (table_options)TABLE_OPTIONS(TABLE_AUTO);
    reject(options, BYTES(sample));
    assert(table_convert_v1(NULL, NULL, 0, &csv) != 0);
    table_free_v1(&csv);
    assert(table_convert_v1(&options, NULL, 0, NULL) != 0);
    table_free_v1(NULL);
    puts("libtable: 64 routes, ownership, embedded NUL, options, colors and errors passed");
}
