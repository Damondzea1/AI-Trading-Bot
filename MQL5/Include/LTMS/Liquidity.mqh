//+------------------------------------------------------------------+
//| Liquidity.mqh                                                    |
//| Equal highs/lows (resting liquidity pools) and sweep detection.  |
//+------------------------------------------------------------------+
#ifndef LTMS_LIQUIDITY_MQH
#define LTMS_LIQUIDITY_MQH

#include "Types.mqh"
#include "Structure.mqh"

//+------------------------------------------------------------------+
//| toleranceInPoints: how close two swing levels must be to count   |
//| as "equal" (i.e. the same resting-liquidity pool).               |
//+------------------------------------------------------------------+
bool LTMS_AnalyzeLiquidity(const string symbol,const ENUM_TIMEFRAMES tf,
                            const int period,const int bars,
                            const double toleranceInPoints,
                            LiquiditySnapshot &out)
  {
   ZeroMemory(out);
   SwingPoint highs[],lows[];
   if(!LTMS_GetSwingPoints(symbol,tf,period,bars,highs,lows))
      return false;
   if(ArraySize(highs)<2 || ArraySize(lows)<2)
      return false;

   double point = SymbolInfoDouble(symbol,SYMBOL_POINT);
   double tol   = toleranceInPoints*point;

   int scanH = MathMin(4,ArraySize(highs));
   int scanL = MathMin(4,ArraySize(lows));

   out.buySideLevel  = highs[0].price;
   out.sellSideLevel = lows[0].price;

   for(int i=0;i<scanH && !out.equalHighs;i++)
      for(int j=i+1;j<scanH;j++)
         if(MathAbs(highs[i].price-highs[j].price)<=tol)
           {
            out.equalHighs=true;
            out.buySideLevel=MathMax(highs[i].price,highs[j].price);
            break;
           }

   for(int i=0;i<scanL && !out.equalLows;i++)
      for(int j=i+1;j<scanL;j++)
         if(MathAbs(lows[i].price-lows[j].price)<=tol)
           {
            out.equalLows=true;
            out.sellSideLevel=MathMin(lows[i].price,lows[j].price);
            break;
           }

   //--- sweep detection on the most recently CLOSED candle
   MqlRates rates[];
   ArraySetAsSeries(rates,true);
   if(CopyRates(symbol,tf,0,3,rates)<3)
      return true; // structural pools still valid even if sweep check fails

   MqlRates last = rates[1]; // last fully closed bar
   double buffer = 2.0*point;

   out.sweptBuySide  = (last.high  > out.buySideLevel + buffer  && last.close < out.buySideLevel);
   out.sweptSellSide = (last.low   < out.sellSideLevel - buffer && last.close > out.sellSideLevel);

   double score=0.0;
   if(out.sweptSellSide) score+=40.0;   // stop hunt below -> reversal up -> bullish
   if(out.sweptBuySide)  score-=40.0;   // stop hunt above -> reversal down -> bearish

   //--- untapped equal-highs/lows act as a magnet (price is statistically drawn to resting liquidity)
   double bid = SymbolInfoDouble(symbol,SYMBOL_BID);
   if(out.equalHighs && !out.sweptBuySide && bid<out.buySideLevel)  score+=10.0;
   if(out.equalLows  && !out.sweptSellSide && bid>out.sellSideLevel) score-=10.0;

   out.score = MathMax(-100.0,MathMin(100.0,score));
   return true;
  }

#endif // LTMS_LIQUIDITY_MQH
