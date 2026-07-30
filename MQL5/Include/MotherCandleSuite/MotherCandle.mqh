//+------------------------------------------------------------------+
//| MotherCandle.mqh                                                  |
//| Mother-candle consolidation: one candle's high/low range acts as  |
//| a container. Every following candle whose BODY (not wick) stays   |
//| inside that range counts as a "filling" candle. The range holds   |
//| until a candle's body (or wick, if configured) breaks outside it. |
//| The breakout candle itself seeds the next mother-candle range,    |
//| so the chart is partitioned into a continuous chain of ranges.    |
//+------------------------------------------------------------------+
#ifndef MCS_MOTHER_CANDLE_MQH
#define MCS_MOTHER_CANDLE_MQH

#include "MCTypes.mqh"

//+------------------------------------------------------------------+
//| Rebuilds the mother-candle chain over the last lookbackBars       |
//| CLOSED candles and reports the state of the currently active one. |
//| breakoutOnClose=true requires a CLOSE beyond the range (confirmed |
//| breakout); false triggers on any wick beyond the range.           |
//+------------------------------------------------------------------+
bool MCS_DetectMotherCandle(const string symbol,const ENUM_TIMEFRAMES tf,
                             const int lookbackBars,const bool breakoutOnClose,
                             MotherCandleSnapshot &out)
  {
   out.state=MC_STATE_SEARCHING;
   out.motherTime=0; out.motherHigh=0.0; out.motherLow=0.0;
   out.fillingCount=0; out.rangePoints=0.0;
   out.breakoutBullish=false; out.breakoutBearish=false; out.breakoutTime=0;

   MqlRates r[];
   ArraySetAsSeries(r,false); // chronological: r[0]=oldest, r[copied-1]=last CLOSED bar
   int copied=CopyRates(symbol,tf,1,lookbackBars,r); // shift 1 = skip the still-forming bar
   if(copied<3)
      return false;

   double motherHigh=r[0].high,motherLow=r[0].low;
   datetime motherTime=r[0].time;
   int fillingCount=0;

   bool lastBreakoutBull=false,lastBreakoutBear=false;
   datetime lastBreakoutTime=0;

   for(int i=1;i<copied;i++)
     {
      double bodyHigh=MathMax(r[i].open,r[i].close);
      double bodyLow =MathMin(r[i].open,r[i].close);

      if(bodyHigh<=motherHigh && bodyLow>=motherLow)
        {
         fillingCount++;
         continue;
        }

      double breakoutHigh = breakoutOnClose? r[i].close : r[i].high;
      double breakoutLow  = breakoutOnClose? r[i].close : r[i].low;
      bool brokeUp   = breakoutHigh>motherHigh;
      bool brokeDown = breakoutLow <motherLow;
      if(!brokeUp && !brokeDown)
        {
         // body pokes outside the range without a qualifying breakout (e.g. wick-only
         // when breakoutOnClose=true) -- treat as still consolidating, don't reset.
         continue;
        }

      lastBreakoutBull = brokeUp && !brokeDown;
      lastBreakoutBear = brokeDown && !brokeUp;
      lastBreakoutTime = r[i].time;

      //--- the breakout candle becomes the next mother candle
      motherHigh=r[i].high;
      motherLow=r[i].low;
      motherTime=r[i].time;
      fillingCount=0;
     }

   out.motherTime=motherTime;
   out.motherHigh=motherHigh;
   out.motherLow=motherLow;
   out.fillingCount=fillingCount;

   double point=SymbolInfoDouble(symbol,SYMBOL_POINT);
   out.rangePoints = (point>0.0)? (motherHigh-motherLow)/point : 0.0;

   if(lastBreakoutTime!=0 && lastBreakoutTime==r[copied-1].time)
     {
      out.breakoutBullish=lastBreakoutBull;
      out.breakoutBearish=lastBreakoutBear;
      out.breakoutTime=lastBreakoutTime;
      out.state = lastBreakoutBull? MC_STATE_BROKEN_UP : MC_STATE_BROKEN_DOWN;
     }
   else
      out.state=MC_STATE_CONSOLIDATING;

   return true;
  }

#endif // MCS_MOTHER_CANDLE_MQH
