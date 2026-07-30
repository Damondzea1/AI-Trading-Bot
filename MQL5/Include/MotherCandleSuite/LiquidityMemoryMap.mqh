//+------------------------------------------------------------------+
//| LiquidityMemoryMap.mqh                                            |
//| Liquidity Sweep Memory Map: an accumulating record of every       |
//| mother-candle edge (a resting liquidity pool) and what has        |
//| happened to it since -- untested, swept-and-reversed, or          |
//| consumed. Unlike a single-bar sweep check, this is persistent     |
//| memory: the caller keeps the array alive across ticks/bars so     |
//| stale/tested pools are never re-offered as fresh targets.         |
//+------------------------------------------------------------------+
#ifndef MCS_LIQUIDITY_MEMORY_MAP_MQH
#define MCS_LIQUIDITY_MEMORY_MAP_MQH

#include "MCTypes.mqh"

//+------------------------------------------------------------------+
//| Registers a new level (call once per mother-candle high/low edge  |
//| when a new mother candle is seeded). De-dupes on (time,side) and  |
//| caps the map at maxLevels, dropping the oldest non-untested level |
//| first so live/untested targets are preserved as long as possible. |
//+------------------------------------------------------------------+
void MCS_MemoryMap_Register(LiquidityMemoryLevel &map[],const double price,
                             const datetime formedTime,const bool isHighSide,
                             const int maxLevels)
  {
   int n=ArraySize(map);
   for(int i=0;i<n;i++)
      if(map[i].formedTime==formedTime && map[i].isHighSide==isHighSide)
         return;

   ArrayResize(map,n+1);
   map[n].price=price;
   map[n].formedTime=formedTime;
   map[n].isHighSide=isHighSide;
   map[n].state=SWEEP_UNTESTED;
   map[n].stateTime=0;

   n=ArraySize(map);
   if(n>maxLevels)
     {
      int drop=-1;
      for(int i=0;i<n;i++)
         if(map[i].state!=SWEEP_UNTESTED) { drop=i; break; }
      if(drop<0) drop=0; // everything still untested -- drop the oldest anyway
      for(int i=drop;i<n-1;i++) map[i]=map[i+1];
      ArrayResize(map,n-1);
     }
  }

//+------------------------------------------------------------------+
//| Re-scans the last scanBars CLOSED candles and updates the state   |
//| of every currently UNTESTED level: first bar after formation that |
//| pierces the level and closes back on the origin side marks it     |
//| swept; a close straight through marks it consumed.                |
//+------------------------------------------------------------------+
bool MCS_MemoryMap_Update(const string symbol,const ENUM_TIMEFRAMES tf,
                           LiquidityMemoryLevel &map[],const int scanBars)
  {
   int n=ArraySize(map);
   if(n==0) return true;

   MqlRates r[];
   ArraySetAsSeries(r,false); // chronological, so the first breach found is the earliest one
   int copied=CopyRates(symbol,tf,1,scanBars,r);
   if(copied<1) return false;

   double point=SymbolInfoDouble(symbol,SYMBOL_POINT);
   double buffer=2.0*point;

   for(int i=0;i<n;i++)
     {
      if(map[i].state!=SWEEP_UNTESTED) continue;
      double lvl=map[i].price;

      for(int b=0;b<copied;b++)
        {
         if(r[b].time<=map[i].formedTime) continue; // only bars after the level formed

         if(map[i].isHighSide && r[b].high>lvl+buffer)
           {
            map[i].state = (r[b].close<lvl)? SWEEP_TAKEN_BEARISH : SWEEP_CONSUMED;
            map[i].stateTime=r[b].time;
            break;
           }
         if(!map[i].isHighSide && r[b].low<lvl-buffer)
           {
            map[i].state = (r[b].close>lvl)? SWEEP_TAKEN_BULLISH : SWEEP_CONSUMED;
            map[i].stateTime=r[b].time;
            break;
           }
        }
     }
   return true;
  }

//+------------------------------------------------------------------+
//| Nearest still-untested level on the requested side of refPrice.   |
//| Used to judge whether a breakout still has a liquidity draw ahead |
//| of it, or is running into already-tapped territory.               |
//+------------------------------------------------------------------+
bool MCS_MemoryMap_NearestUntested(const LiquidityMemoryLevel &map[],const double refPrice,
                                    const bool aboveSide,LiquidityMemoryLevel &out)
  {
   bool found=false;
   double bestDist=DBL_MAX;
   int n=ArraySize(map);
   for(int i=0;i<n;i++)
     {
      if(map[i].state!=SWEEP_UNTESTED) continue;
      if(aboveSide  && map[i].price<=refPrice) continue;
      if(!aboveSide && map[i].price>=refPrice) continue;

      double d=MathAbs(map[i].price-refPrice);
      if(d<bestDist) { bestDist=d; out=map[i]; found=true; }
     }
   return found;
  }

#endif // MCS_LIQUIDITY_MEMORY_MAP_MQH
