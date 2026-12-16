/*
 * libFuzzer harness: xlsxio reader, callback API, from memory.
 *
 * The input is an .xlsx file (a ZIP container). It is opened with xlsxioread_open_memory, which reads
 * the archive through xlsxio's own minizip memory callbacks (minizip_io_memory_*), then every sheet
 * listed in the workbook is processed with xlsxioread_process (cell + row callbacks), plus the
 * default (NULL = first) sheet. That walks [Content_Types].xml, the workbook rels, sharedStrings,
 * styles and each sheet's XML through the expat callbacks in lib/xlsxio_read.c.
 *
 * The XLSXIOREAD_SKIP_* flags come from a hash of the input, so every input still is a plain .xlsx
 * (seeds and Mayhem's file mutations stay valid archives) while each flag combination gets exercised.
 */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "xlsxio_read.h"

struct ctx {
  xlsxioreader reader;
  unsigned int flags;
  size_t cells;
  size_t bytes;
  int sheets;
};

static int cell_cb(size_t row, size_t col, const XLSXIOCHAR* value, void* data)
{
  struct ctx* c = (struct ctx*)data;
  (void)row; (void)col;
  c->cells++;
  if (value) {
    c->bytes += strlen(value);
  }
  return 0;
}

static int row_cb(size_t row, size_t maxcol, void* data)
{
  (void)row; (void)maxcol; (void)data;
  return 0;
}

static int sheet_cb(const XLSXIOCHAR* name, void* data)
{
  struct ctx* c = (struct ctx*)data;
  /* bound the work per input: an archive may list any number of sheets */
  if (++c->sheets > 16)
    return 1;
  xlsxioread_process(c->reader, name, c->flags, cell_cb, row_cb, c);
  return 0;
}

int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size)
{
  struct ctx c;
  unsigned int h = 0;
  size_t i;
  void* copy;
  if (size == 0)
    return 0;
  for (i = 0; i < size; i++)
    h = h * 31 + data[i];
  /* xlsxioread_open_memory takes a non-const buffer; give it a malloc'd copy it frees (freedata=1) */
  if ((copy = malloc(size)) == NULL)
    return 0;
  memcpy(copy, data, size);
  memset(&c, 0, sizeof(c));
  c.flags = h & 0x0f;
  if ((c.reader = xlsxioread_open_memory(copy, size, 1)) == NULL)
    return 0;
  xlsxioread_list_sheets(c.reader, sheet_cb, &c);
  xlsxioread_process(c.reader, NULL, c.flags, cell_cb, row_cb, &c);
  xlsxioread_close(c.reader);
  return 0;
}
