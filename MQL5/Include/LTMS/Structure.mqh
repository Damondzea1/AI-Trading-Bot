//+------------------------------------------------------------------+
//| Structure.mqh                                                    |
//| Market structure: swing highs/lows, HH/HL/LH/LL, BOS, CHOCH/MSS. |
//| Pure price-action, no indicators. Works on any symbol/timeframe. |
//+------------------------------------------------------------------+
#ifndef LTMS_STRUCTURE_MQH
#define LTMS_STRUCTURE_MQH

#include "Types.mqh"

//+------------------------------------------------------------------+
//| Find fractal swing points over the last `bars` candles.          |
//| period = number of bars required on each side to confirm a swing.|
//| Output arrays are ordered newest-first (index 0 = most recent).  |
//+------------------------------------------------------------------+
bool LTMS_GetSwingPoints(const string symbol,const ENUM_TIMEFRAMES tf,
                          const int period,const int bars,
                          SwingPoint &highsOut[],SwingPoint &lowsOut[])
  {
   ArrayResize(highsOut,0);
   ArrayResize(lowsOut,0);

   int need = bars+2*period+2;
   double high[],low[];
   datetime time[];
   ArraySetAsSeries(high,true);
   ArraySetAsSeries(low,true);
   ArraySetAsSeries(time,true);

   int copiedH = CopyHigh(symbol,tf,0,need,high);
   int copiedL = CopyLow(symbol,tf,0,need,low);
   int copiedT = CopyTime(symbol,tf,0,need,time);
   if(copiedH<need || copiedL<need || copiedT<need || copiedH<=0)
      return false;

   int last = need-period-1;
   for(int i=period;i<last;i++)
     {
      bool isHigh=true,isLow=true;
      for(int k=1;k<=period;k++)
        {
         if(high[i] <= high[i-k] || high[i] <= high[i+k]) isHigh=false;
         if(low[i]  >= low[i-k]  || low[i]  >= low[i+k])  isLow=false;
        }
      if(isHigh)
        {
         int n=ArraySize(highsOut);
         ArrayResize(highsOut,n+1);
         highsOut[n].time=time[i];
         highsOut[n].price=high[i];
         highsOut[n].isHigh=true;
         highsOut[n].shift=i;
        }
      if(isLow)
        {
         int n=ArraySize(lowsOut);
         ArrayResize(lowsOut,n+1);
         lowsOut[n].time=time[i];
         lowsOut[n].price=low[i];
         lowsOut[n].isHigh=false;
         lowsOut[n].shift=i;
        }
     }
   return (ArraySize(highsOut)>0 && ArraySize(lowsOut)>0);
  }

//+------------------------------------------------------------------+
//| Build a full structure snapshot: bias, BOS, CHOCH/MSS, score.    |
//+------------------------------------------------------------------+
bool LTMS_AnalyzeStructure(const string symbol,const ENUM_TIMEFRAMES tf,
                            const int period,const int bars,
                            StructureSnapshot &out)
  {
   ZeroMemory(out);
   SwingPoint highs[],lows[];
   if(!LTMS_GetSwingPoints(symbol,tf,period,bars,highs,lows))
      return false;
   if(ArraySize(highs)<2 || ArraySize(lows)<2)
      return false;

   out.lastSwingHigh = highs[0].price;
   out.prevSwingHigh  = highs[1].price;
   out.lastSwingLow  = lows[0].price;
   out.prevSwingLow   = lows[1].price;
   out.confirmedSwings = ArraySize(highs)+ArraySize(lows);

   bool higherHigh = out.lastSwingHigh > out.prevSwingHigh;
   bool higherLow  = out.lastSwingLow  > out.prevSwingLow;
   bool lowerHigh  = out.lastSwingHigh < out.prevSwingHigh;
   bool lowerLow   = out.lastSwingLow  < out.prevSwingLow;

   if(higherHigh && higherLow)
      out.bias = TREND_BULLISH;
   else if(lowerHigh && lowerLow)
      out.bias = TREND_BEARISH;
   else
      out.bias = TREND_RANGING;

   double close0 = SymbolInfoDouble(symbol,SYMBOL_BID);
   MqlRates rates[];
   ArraySetAsSeries(rates,true);
   if(CopyRates(symbol,tf,0,3,rates)>0)
      close0 = rates[0].close;

   //--- Break of Structure: close beyond the last confirmed swing in the trend direction
   out.bosBullish = (out.bias==TREND_BULLISH && close0>out.lastSwingHigh);
   out.bosBearish = (out.bias==TREND_BEARISH && close0<out.lastSwingLow);

   //--- Change of Character / Market Structure Shift: close breaks structure AGAINST the trend
   out.chochBullish = (out.bias!=TREND_BULLISH && close0>out.lastSwingHigh);
   out.chochBearish = (out.bias!=TREND_BEARISH && close0<out.lastSwingLow);

   //--- score: base bias strength + bonus for confirmation, penalty when ranging
   double score=0.0;
   if(out.bias==TREND_BULLISH) score=55.0;
   else if(out.bias==TREND_BEARISH) score=-55.0;
   else score=0.0;

   if(out.bosBullish) score+=25.0;
   if(out.bosBearish) score-=25.0;
   if(out.chochBullish) score=MathMax(score,0.0)+30.0; // fresh reversal, override stale bearish score
   if(out.chochBearish) score=MathMin(score,0.0)-30.0;

   out.score = MathMax(-100.0,MathMin(100.0,score));
   return true;
  }

#endif // LTMS_STRUCTURE_MQH
