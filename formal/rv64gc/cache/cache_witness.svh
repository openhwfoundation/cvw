// cache_witness.svh: in the proof that cache_model.sv allows everything that the RTL does, its free choices are the RTL's
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
  assign AnyHit     = `CACHE_WITNESS.WitHit;
  assign AnyDirty   = `CACHE_WITNESS.WitDirty;
  assign AnyEvict   = `CACHE_WITNESS.WitEvict;
  assign AnySample  = `CACHE_WITNESS.WitSample;
  assign AnyLine    = `CACHE_WITNESS.WitLine;
  assign AnyBusLine = `CACHE_WITNESS.CacheBusAdr[PA_BITS-1:OFFSETLEN];
  assign AnyData    = `CACHE_WITNESS.ReadDataWord;
  assign AnyMem     = `CACHE_WITNESS.WitMem;
