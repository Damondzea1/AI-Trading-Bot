//+------------------------------------------------------------------+
//| SMC.mqh                                                          |
//| Smart Money Concepts: premium/discount/equilibrium, fair value   |
//| gaps, and order blocks, derived from raw price action.           |
//+------------------------------------------------------------------+
#ifndef LTMS_SMC_MQH
#define LTMS_SMC_MQH

#include "Types.mqh"
#include "Structure.mqh"

//+------------------------------------------------------------------+
//| 3-candle Fair Value Gap detection on the last closed candles.    |
//+------------------------------------------------------------------+
void LTMS_DetectFVG(const MqlRates &r[],SMCSnapshot &out)
  {
   // r is series-indexed (0 = current forming bar). Use last 3 CLOSED bars: r[3],r[2],r[1]
   if(ArraySize(r)<4) return;
   MqlRates c1=r[3]; // oldest of the three
   MqlRates c3=r[1]; // newest of the three (last closed)

   if(c3.low>c1.high)
     {
      out.bullishFVG=true;
      out.fvgBottomBull=c1.high;
      out.fvgTopBull=c3.low;
     }
   if(c3.high<c1.low)
     {
      out.bearishFVG=true;
      out.fvgTopBear=c1.low;
      out.fvgBottomBear=c3.high;
     }
  }

//+------------------------------------------------------------------+
//| Order block: last opposite-colour candle before a displacement   |
//| candle (body >= avgBody * impulseFactor) that breaks structure.  |
//+------------------------------------------------------------------+
void LTMS_DetectOrderBlocks(const MqlRates &r[],const double rangeHigh,const double rangeLow,
                             const double impulseFactor,SMCSnapshot &out)
  {
   int n=ArraySize(r);
   if(n<10) return;

   double sumBody=0.0;
   for(int i=1;i<n;i++) sumBody+=MathAbs(r[i].close-r[i].open);
   double avgBody=sumBody/(n-1);
   if(avgBody<=0.0) return;

   for(int i=1;i<n-1;i++)
     {
      MqlRates impulse = r[i];      // more recent (potential displacement)
      MqlRates base     = r[i+1];   // candle immediately before it (potential OB)
      double body = MathAbs(impulse.close-impulse.open);
      bool isDisplacement = (body >= avgBody*impulseFactor);
      if(!isDisplacement) continue;

      bool impulseBullish = impulse.close>impulse.open;
      bool baseBearish    = base.close<base.open;
      bool baseBullish    = base.close>base.open;

      if(!out.bullishOB && impulseBullish && baseBearish && impulse.close>rangeHigh)
        {
         out.bullishOB=true;
         out.obHighBull=base.high;
         out.obLowBull=base.low;
        }
      if(!out.bearishOB && !impulseBullish && baseBullish && impulse.close<rangeLow)
        {
         out.bearishOB=true;
         out.obHighBear=base.high;
         out.obLowBear=base.low;
        }
      if(out.bullishOB && out.bearishOB) break;
     }
  }

bool LTMS_AnalyzeSMC(const string symbol,const ENUM_TIMEFRAMES tf,
                      const int structurePeriod,const int structureBars,
                      const int obScanBars,const double impulseFactor,
                      SMCSnapshot &out)
  {
   // NOTE: do not ZeroMemory() this struct -- SMCSnapshot contains a `string` member
   // (zone), and ZeroMemory on a string's reference-counted handle is unsafe/undefined.
   out.zone="EQUILIBRIUM";
   out.bullishFVG=false; out.bearishFVG=false;
   out.bullishOB=false;  out.bearishOB=false;
   out.rangeHigh=0.0; out.rangeLow=0.0; out.equilibrium=0.0;
   out.fvgTopBull=0.0; out.fvgBottomBull=0.0; out.fvgTopBear=0.0; out.fvgBottomBear=0.0;
   out.obHighBull=0.0; out.obLowBull=0.0; out.obHighBear=0.0; out.obLowBear=0.0;
   out.score=0.0;

   SwingPoint highs[],lows[];
   if(!LTMS_GetSwingPoints(symbol,tf,structurePeriod,structureBars,highs,lows))
      return false;
   if(ArraySize(highs)<3 || ArraySize(lows)<3)
      return false;

   out.rangeHigh = MathMax(highs[0].price,MathMax(highs[1].price,highs[2].price));
   out.rangeLow  = MathMin(lows[0].price, MathMin(lows[1].price, lows[2].price));
   out.equilibrium = (out.rangeHigh+out.rangeLow)/2.0;

   double bid = SymbolInfoDouble(symbol,SYMBOL_BID);
   double band = 0.05*(out.rangeHigh-out.rangeLow);
   if(bid>out.equilibrium+band) out.zone="PREMIUM";
   else if(bid<out.equilibrium-band) out.zone="DISCOUNT";
   else out.zone="EQUILIBRIUM";

   int need = MathMax(obScanBars,10)+2;
   MqlRates rates[];
   ArraySetAsSeries(rates,true);
   if(CopyRates(symbol,tf,0,need,rates)<need)
      return true; // zone info still valid without FVG/OB

   LTMS_DetectFVG(rates,out);
   LTMS_DetectOrderBlocks(rates,out.rangeHigh,out.rangeLow,impulseFactor,out);

   double score=0.0;
   if(out.zone=="DISCOUNT") score+=15.0;
   if(out.zone=="PREMIUM")  score-=15.0;

   if(out.bullishFVG && bid>=out.fvgBottomBull && bid<=out.fvgTopBull+band) score+=15.0;
   if(out.bearishFVG && bid<=out.fvgTopBear && bid>=out.fvgBottomBear-band) score-=15.0;

   if(out.bullishOB && bid>=out.obLowBull && bid<=out.obHighBull) score+=20.0;
   if(out.bearishOB && bid<=out.obHighBear && bid>=out.obLowBear) score-=20.0;

   out.score = MathMax(-100.0,MathMin(100.0,score));
   return true;
  }

#endif // LTMS_SMC_MQH
