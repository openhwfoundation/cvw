// lrat-trim.c
//
// Purpose: Shorten an LRAT proof (stdin to stdout) before ACL2 checks it.  Keeps the steps the empty clause
//          needs, numbered without gaps, deletes each clause after its last use, and sorts literals, which
//          ACL2's checker expects.
//          Not trusted: ACL2 checks the proof that comes out against the formula it wrote itself.
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static char buf[1 << 20];
static size_t have, at;
static int next(void) {
  if (at == have) { have = fread(buf, 1, sizeof buf, stdin); at = 0; if (!have) return EOF; }
  return (unsigned char)buf[at++];
}
static int number(long *v) { // 1: a number, 0: the letter d, -1: end of file
  int c = next(), neg = 0;
  while (c == ' ' || c == '\n' || c == '\r') c = next();
  if (c == EOF) return -1;
  if (c == 'd') return 0;
  if (c == '-') { neg = 1; c = next(); }
  if (c < '0' || c > '9') { fprintf(stderr, "lrat-trim: bad input\n"); exit(1); }
  for (*v = 0; c >= '0' && c <= '9'; c = next()) *v = 10 * *v + (c - '0');
  if (neg) *v = -*v;
  return 1;
}
static void *grow(void *p, size_t *cap, size_t need, size_t size) {
  if (need <= *cap) return p;
  size_t old = *cap;
  *cap = need + need / 2 + 1024;
  p = realloc(p, *cap * size);
  if (!p) { fprintf(stderr, "lrat-trim: out of memory\n"); exit(1); }
  memset((char *)p + old * size, 0, (*cap - old) * size);
  return p;
}
static int by_variable(const void *a, const void *b) { return abs(*(const int *)a) - abs(*(const int *)b); }

int main(void) {
  int *data = 0; size_t datacap = 0, n = 0;       // literals, 0, hints, 0 for each step
  size_t *start = 0, startcap = 0;                // where a step begins, plus one; 0 for a clause of the formula
  int *last = 0; size_t lastcap = 0;              // the last step that uses a clause
  int *head = 0, *link = 0; size_t headcap = 0, linkcap = 0; // clauses to delete after a step
  long id, v, first = 0, empty = 0; int k;
  while (!empty && number(&id) > 0) {
    if (id > 2000000000) { fprintf(stderr, "lrat-trim: too many steps\n"); exit(1); }
    k = number(&v);
    if (k != 0 && !first) first = id;             // clauses below this are the formula's
    if (k == 0) { do number(&v); while (v); continue; }
    start = grow(start, &startcap, id + 1, sizeof *start);
    start[id] = n + 1;
    if (k == 1 && v == 0) empty = id;
    for (int zeros = 0;;) {
      data = grow(data, &datacap, n + 1, sizeof *data);
      data[n++] = (int)v;
      if (v == 0 && ++zeros == 2) break;
      if (number(&v) != 1) { fprintf(stderr, "lrat-trim: proof cut short\n"); exit(1); }
    }
  }
  if (!empty) return 0; // satisfiable or stopped: no proof
  last = grow(last, &lastcap, empty + 1, sizeof *last);
  head = grow(head, &headcap, empty + 1, sizeof *head);
  link = grow(link, &linkcap, empty + 1, sizeof *link);
  int *name = calloc(empty + 1, sizeof *name);    // new numbers
  if (!name) { fprintf(stderr, "lrat-trim: out of memory\n"); exit(1); }
  last[empty] = (int)empty;
  for (long i = empty; i > 0; i--) {
    if (!last[i] || (size_t)i >= startcap || !start[i]) continue;
    int *p = data + start[i] - 1;
    while (*p++) ;
    for (; *p; p++) if (!last[abs(*p)]) { int c = abs(*p); last[c] = (int)i; link[c] = head[i]; head[i] = c; }
  }
  for (long i = 1, m = first; i <= empty; i++) {
    if (i < first) name[i] = (int)i;
    if (!last[i] || !start[i]) continue;
    name[i] = (int)m++;
    int *p = data + start[i] - 1, *q = p;
    while (*q) q++;
    if (q - p > 1) qsort(p + 1, q - p - 1, sizeof *p, by_variable);
    printf("%d", name[i]);
    for (; p < q; p++) printf(" %d", *p);
    printf(" 0");
    for (q++; *q; q++) printf(" %d", *q < 0 ? -name[-*q] : name[*q]);
    printf(" 0\n");
    if (i != empty && head[i]) {
      printf("%d d", name[i]);
      for (int c = head[i]; c; c = link[c]) printf(" %d", name[c]);
      printf(" 0\n");
    }
  }
  return 0;
}
