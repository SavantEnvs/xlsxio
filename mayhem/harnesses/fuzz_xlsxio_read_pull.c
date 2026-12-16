/*
 * libFuzzer harness: xlsxio reader, pull API (sheet list + row/cell iterators), from memory.
 *
 * The input is an .xlsx file. It is opened with xlsxioread_open_memory; the sheet names come from
 * xlsxioread_sheetlist_open/next, and each sheet (plus the default NULL sheet) is read row by row
 * with xlsxioread_sheet_open / _next_row and the typed cell getters (_next_cell, _next_cell_string,
 * _next_cell_int, _next_cell_float, _next_cell_datetime), which resume the expat parser between
 * calls (expat_process_zip_file_resume). The getter used for each cell rotates by a hash of the
 * input, and the XLSXIOREAD_SKIP_* flags come from the same hash.
 */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "xlsxio_read.h"

#define MAX_SHEETS 16
#define MAX_ROWS 4096
#define MAX_CELLS 65536

static void read_sheet(xlsxioreader reader, const char* name, unsigned int flags, unsigned int sel)
{
  xlsxioreadersheet sheet;
  size_t rows = 0, cells = 0;
  if ((sheet = xlsxioread_sheet_open(reader, name, flags)) == NULL)
    return;
  while (rows++ < MAX_ROWS && xlsxioread_sheet_next_row(sheet)) {
    int more = 1;
    while (more && cells++ < MAX_CELLS) {
      switch ((sel + cells) % 5) {
        case 0: {
          char* v = xlsxioread_sheet_next_cell(sheet);
          more = (v != NULL);
          xlsxioread_free(v);
          break;
        }
        case 1: {
          char* v = NULL;
          more = xlsxioread_sheet_next_cell_string(sheet, &v) > 0;
          xlsxioread_free(v);
          break;
        }
        case 2: {
          int64_t v;
          more = xlsxioread_sheet_next_cell_int(sheet, &v) > 0;
          break;
        }
        case 3: {
          double v;
          more = xlsxioread_sheet_next_cell_float(sheet, &v) > 0;
          break;
        }
        default: {
          time_t v;
          more = xlsxioread_sheet_next_cell_datetime(sheet, &v) > 0;
          break;
        }
      }
    }
    (void)xlsxioread_sheet_last_row_index(sheet);
    (void)xlsxioread_sheet_last_column_index(sheet);
  }
  (void)xlsxioread_sheet_flags(sheet);
  xlsxioread_sheet_close(sheet);
}

int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size)
{
  xlsxioreader reader;
  xlsxioreadersheetlist list;
  char* names[MAX_SHEETS];
  int n = 0, i;
  unsigned int h = 0, flags;
  size_t k;
  void* copy;
  if (size == 0)
    return 0;
  for (k = 0; k < size; k++)
    h = h * 31 + data[k];
  flags = h & 0x0f;
  if ((copy = malloc(size)) == NULL)
    return 0;
  memcpy(copy, data, size);
  if ((reader = xlsxioread_open_memory(copy, size, 1)) == NULL)
    return 0;
  if ((list = xlsxioread_sheetlist_open(reader)) != NULL) {
    const char* name;
    /* names are owned by the list and only valid until the next call: copy them */
    while (n < MAX_SHEETS && (name = xlsxioread_sheetlist_next(list)) != NULL)
      if ((names[n] = strdup(name)) != NULL)
        n++;
    xlsxioread_sheetlist_close(list);
  }
  for (i = 0; i < n; i++) {
    read_sheet(reader, names[i], flags, h >> 4);
    free(names[i]);
  }
  read_sheet(reader, NULL, flags, h >> 8);
  xlsxioread_close(reader);
  return 0;
}
