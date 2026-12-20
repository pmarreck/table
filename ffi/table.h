#ifndef TABLE_CONVERTER_H
#define TABLE_CONVERTER_H
#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define TABLE_ABI_VERSION 1
enum table_format {
    TABLE_AUTO = 0, TABLE_CSV, TABLE_TSV, TABLE_MARKDOWN, TABLE_ASCII,
    TABLE_ANSI, TABLE_IR, TABLE_NDJSON, TABLE_HTML, TABLE_JSONL = TABLE_NDJSON
};
enum table_flags {
    TABLE_HEADER = 1, TABLE_ALLOW_LOSSY = 2, TABLE_PLAIN = 4,
    TABLE_COLOR_ALWAYS = 8, TABLE_KEYS = 16, TABLE_ARRAYS = 32,
    TABLE_EMPTY_TO_NULL = 64, TABLE_COLOR_NEVER = 128
};
enum table_warning {
    TABLE_COLOR_DISCARDED = 1, TABLE_MIXED_COLOR = 2
};
enum table_alignment {
    TABLE_ALIGN_AUTO, TABLE_ALIGN_LEFT, TABLE_ALIGN_RIGHT, TABLE_ALIGN_CENTER
};
enum table_overflow {
    TABLE_CLIP_AUTO, TABLE_TRUNCATE_LEFT, TABLE_TRUNCATE_RIGHT,
    TABLE_PREFIX_ELLIPSIS, TABLE_SUFFIX_ELLIPSIS
};
enum table_decimal { TABLE_PERIOD, TABLE_COMMA, TABLE_ARABIC_DECIMAL };
#define TABLE_INHERIT UINT32_MAX

typedef struct {
    uint32_t index; /* zero based */
    uint32_t width; /* 0 for automatic */
    uint32_t alignment, overflow; /* TABLE_INHERIT uses the global value */
} table_column;

typedef struct {
    uint32_t from, to, flags, width;
    uint32_t decimal, alignment, overflow;
    const table_column *columns;
    size_t column_count;
    const char *glyphs; /* UTF-8 bytes of the CLI's --visual-glyphs list */
    size_t glyphs_len;
} table_options;

#define TABLE_OPTIONS(dest) { TABLE_AUTO, (dest), TABLE_HEADER, 80, \
    TABLE_PERIOD, TABLE_ALIGN_AUTO, TABLE_CLIP_AUTO, NULL, 0, NULL, 0 }

typedef struct {
    const unsigned char *data; /* output on success, UTF-8 diagnostic on error */
    size_t len;
    uint32_t source, rows, columns, warnings; /* rows excludes the header */
} table_result;

/* Returns zero on success. No strings or buffers require a NUL terminator.
 * All input ranges must be readable for the call, or NULL with zero length.
 * Pass a writable, non-overlapping result with no outstanding buffer.
 * Its bytes live until table_free_v1, independently of later calls.
 * Release success and error results alike. No global initialization required. */
int table_convert_v1(const table_options *options, const void *input,
                     size_t input_len, table_result *result);
/* Clears the result. Safe on NULL or an already cleared result. */
void table_free_v1(table_result *result);

#ifdef __cplusplus
}
#endif
#endif
