//+------------------------------------------------------------------+
//|                                    MotherCandleConsolidation.mq5 |
//| Modular decision-support indicator, not an entry-signal script.  |
//| It never calls OrderSend/CTrade -- it only surfaces context so a  |
//| trader (or an EA reading its buffers via iCustom) can decide      |
//| whether the current market state permits considering a trade.    |
//|                                                                    |
//| Modules combined (see MQL5/Include/MotherCandleSuite/*.mqh):      |
//|   1. Mother Candle Consolidation -- one candle's high/low range   |
//|      contains the following candles' bodies until a breakout.     |
//|   2. Liquidity Sweep Memory Map -- remembers every mother-candle  |
//|      edge as a liquidity pool and tracks untested/swept/consumed. |
//|   3. Volatility Budget Gauge -- ATR-based estimate of how much of |
//|      the day's typical range has already been spent.              |
//|   4. Trade Permission Firewall -- folds 1-3 (plus range/spread)   |
//|      into a chain of named PERMIT/DENY gates.                     |
//|                                                                    |
//| Buffers 2-3 are calculation-only (DRAW_NONE) so any EA can         |
//| iCustom() this indicator and CopyBuffer() the latest firewall      |
//| verdict / volatility-budget reading without re-implementing the    |
//| logic. The chart objects (box, memory-map rays, dashboard text)   |
//| are the human-facing decision-support view.                       |
//+------------------------------------------------------------------+
#property copyright "AI-Trading-Bot"
#property version   "1.00"
#property strict
#property indicator_chart_window
#property indicator_buffers 4
#property indicator_plots   0

#include <MotherCandleSuite\MCTypes.mqh>
#include <MotherCandleSuite\MotherCandle.mqh>
#include <MotherCandleSuite\LiquidityMemoryMap.mqh>
#include <MotherCandleSuite\VolatilityBudget.mqh>
#include <MotherCandleSuite\TradeFirewall.mqh>

input int    InpLookbackBars       = 300;   // bars scanned to rebuild the mother-candle chain
input bool   InpBreakoutOnClose    = true;  // require a CLOSE beyond the range (else any wick)
input int    InpFreshnessBars      = 5;     // breakout counted "fresh" for this many bars
input int    InpATRPeriod          = 14;
input double InpBudgetMultiplier   = 6.0;   // expected day range = ATR * this
input double InpExhaustionPct      = 85.0;  // % of budget used before the gauge calls it exhausted
input double InpMinRangeSpreadMult = 8.0;   // mother range must exceed spread * this
input int    InpMemoryMaxLevels    = 40;    // max liquidity levels remembered at once
input int    InpMemoryScanBars     = 200;   // bars re-scanned each update for sweep state
input bool   InpShowDashboard      = true;
input string InpObjectPrefix       = "MCS_";

double BufMotherHigh[];        // calc-only: current mother-candle high
double BufMotherLow[];         // calc-only: current mother-candle low
double BufFirewallVerdict[];   // calc-only: +1 PERMIT, -1 DENY
double BufVolatilityUsedPct[]; // calc-only: 0..200, % of volatility budget used

LiquidityMemoryLevel g_memoryMap[];
datetime             g_lastMotherTime=0;

int OnInit()
  {
   SetIndexBuffer(0,BufMotherHigh,INDICATOR_CALCULATIONS);
   SetIndexBuffer(1,BufMotherLow,INDICATOR_CALCULATIONS);
   SetIndexBuffer(2,BufFirewallVerdict,INDICATOR_CALCULATIONS);
   SetIndexBuffer(3,BufVolatilityUsedPct,INDICATOR_CALCULATIONS);
   ArraySetAsSeries(BufMotherHigh,true);
   ArraySetAsSeries(BufMotherLow,true);
   ArraySetAsSeries(BufFirewallVerdict,true);
   ArraySetAsSeries(BufVolatilityUsedPct,true);

   IndicatorSetString(INDICATOR_SHORTNAME,"Mother Candle Consolidation Suite");
   ArrayResize(g_memoryMap,0);
   g_lastMotherTime=0;
   return(INIT_SUCCEEDED);
  }

void OnDeinit(const int reason)
  {
   ObjectsDeleteAll(0,InpObjectPrefix);
  }

int OnCalculate(const int rates_total,const int prev_calculated,
                 const datetime &time[],const double &open[],const double &high[],
                 const double &low[],const double &close[],const long &tick_volume[],
                 const long &volume[],const int &spread[])
  {
   if(rates_total<InpLookbackBars)
      return 0;

   string symbol=_Symbol;
   ENUM_TIMEFRAMES tf=(ENUM_TIMEFRAMES)_Period;

   //--- 1) mother-candle consolidation / breakout state
   MotherCandleSnapshot mc;
   if(!MCS_DetectMotherCandle(symbol,tf,InpLookbackBars,InpBreakoutOnClose,mc))
      return rates_total;

   //--- 2) liquidity sweep memory map: register the active mother candle's edges once
   //       per new mother candle, then refresh sweep state on every call
   if(mc.motherTime!=g_lastMotherTime)
     {
      MCS_MemoryMap_Register(g_memoryMap,mc.motherHigh,mc.motherTime,true, InpMemoryMaxLevels);
      MCS_MemoryMap_Register(g_memoryMap,mc.motherLow, mc.motherTime,false,InpMemoryMaxLevels);
      g_lastMotherTime=mc.motherTime;
     }
   MCS_MemoryMap_Update(symbol,tf,g_memoryMap,InpMemoryScanBars);

   //--- 3) volatility budget gauge
   VolatilityBudgetSnapshot vb;
   MCS_AnalyzeVolatilityBudget(symbol,tf,InpATRPeriod,InpBudgetMultiplier,InpExhaustionPct,vb);

   //--- 4) trade permission firewall -- decision support only, never an order
   double currentPrice=SymbolInfoDouble(symbol,SYMBOL_BID);
   FirewallSnapshot fw;
   MCS_EvaluateFirewall(symbol,tf,mc,vb,g_memoryMap,InpFreshnessBars,InpMinRangeSpreadMult,
                         currentPrice,fw);

   //--- publish the latest reading so any EA can iCustom + CopyBuffer this indicator
   BufMotherHigh[0]=mc.motherHigh;
   BufMotherLow[0]=mc.motherLow;
   BufFirewallVerdict[0]=(fw.overall==FW_PERMIT)? 1.0 : -1.0;
   BufVolatilityUsedPct[0]=vb.usedPct;

   //--- human-facing view
   DrawMotherBox(mc);
   DrawMemoryMap(g_memoryMap);
   if(InpShowDashboard)
      DrawDashboard(mc,vb,fw);

   return rates_total;
  }

//+------------------------------------------------------------------+
//| Draws/updates the active mother-candle range as a rectangle.     |
//+------------------------------------------------------------------+
void DrawMotherBox(const MotherCandleSnapshot &mc)
  {
   string name=InpObjectPrefix+"MotherBox";
   datetime t2=TimeCurrent()+PeriodSeconds()*5;

   if(ObjectFind(0,name)<0)
     {
      ObjectCreate(0,name,OBJ_RECTANGLE,0,mc.motherTime,mc.motherHigh,t2,mc.motherLow);
      ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,name,OBJPROP_HIDDEN,true);
      ObjectSetInteger(0,name,OBJPROP_BACK,true);
     }
   else
     {
      ObjectMove(0,name,0,mc.motherTime,mc.motherHigh);
      ObjectMove(0,name,1,t2,mc.motherLow);
     }

   color c = (mc.state==MC_STATE_CONSOLIDATING)? clrSlateGray :
             (mc.state==MC_STATE_BROKEN_UP)?     clrForestGreen : clrCrimson;
   ObjectSetInteger(0,name,OBJPROP_COLOR,c);
   ObjectSetInteger(0,name,OBJPROP_FILL,mc.state==MC_STATE_CONSOLIDATING);
   ObjectSetInteger(0,name,OBJPROP_STYLE,STYLE_SOLID);
  }

//+------------------------------------------------------------------+
//| Draws every still-untested liquidity level as a dashed ray.      |
//+------------------------------------------------------------------+
void DrawMemoryMap(const LiquidityMemoryLevel &map[])
  {
   string prefix=InpObjectPrefix+"Lvl_";
   ObjectsDeleteAll(0,prefix);

   datetime rayEnd=TimeCurrent()+PeriodSeconds()*20;
   int n=ArraySize(map);
   for(int i=0;i<n;i++)
     {
      if(map[i].state!=SWEEP_UNTESTED) continue;

      string name=prefix+IntegerToString((int)map[i].formedTime)+(map[i].isHighSide?"H":"L");
      ObjectCreate(0,name,OBJ_TREND,0,map[i].formedTime,map[i].price,rayEnd,map[i].price);
      ObjectSetInteger(0,name,OBJPROP_RAY_RIGHT,true);
      ObjectSetInteger(0,name,OBJPROP_STYLE,STYLE_DASH);
      ObjectSetInteger(0,name,OBJPROP_WIDTH,1);
      ObjectSetInteger(0,name,OBJPROP_COLOR,map[i].isHighSide?clrDarkOrange:clrTeal);
      ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,name,OBJPROP_BACK,true);
     }
  }

//+------------------------------------------------------------------+
//| Text dashboard: current state of all four modules, plain-English.|
//+------------------------------------------------------------------+
void DrawDashboard(const MotherCandleSnapshot &mc,const VolatilityBudgetSnapshot &vb,
                    const FirewallSnapshot &fw)
  {
   int x=10,y=20,lineH=15;

   string stateTxt = (mc.state==MC_STATE_CONSOLIDATING)? "CONSOLIDATING" :
                      (mc.state==MC_STATE_BROKEN_UP)?     "BROKEN UP"     :
                      (mc.state==MC_STATE_BROKEN_DOWN)?   "BROKEN DOWN"   : "SEARCHING";

   DashLabel("Hdr","Mother Candle Consolidation Suite (decision support only)",x,y,clrWhite,true);
   y+=lineH+4;

   DashLabel("MC1",StringFormat("Mother Candle: %s | range %.1f pts | filling %d",
                                 stateTxt,mc.rangePoints,mc.fillingCount),x,y,clrSilver);
   y+=lineH;

   int used=(int)MathRound(MathMin(100.0,vb.usedPct)/10.0);
   string gauge="["+MCS_Repeat("#",used)+MCS_Repeat("-",10-used)+"]";
   DashLabel("VB1",StringFormat("Volatility Budget: %s %.0f%% used (ATR %s)",
                                 gauge,vb.usedPct,DoubleToString(vb.atr,_Digits)),
             x,y,vb.exhausted?clrOrange:clrSilver);
   y+=lineH;

   int untested=0;
   int mapCount=ArraySize(g_memoryMap);
   for(int i=0;i<mapCount;i++)
      if(g_memoryMap[i].state==SWEEP_UNTESTED) untested++;
   DashLabel("LM1",StringFormat("Liquidity Memory Map: %d level(s) tracked, %d untested",
                                 mapCount,untested),x,y,clrSilver);
   y+=lineH+4;

   color fwColor=(fw.overall==FW_PERMIT)? clrLime : clrRed;
   DashLabel("FW0",StringFormat("Trade Permission Firewall: %s",
                                 fw.overall==FW_PERMIT?"PERMIT":"DENY"),x,y,fwColor,true);
   y+=lineH;

   for(int i=0;i<fw.gateCount;i++)
     {
      color gc=(fw.gates[i].verdict==FW_PERMIT)? clrLime : clrRed;
      string mark=(fw.gates[i].verdict==FW_PERMIT)? "[OK]" : "[X]";
      DashLabel("FWg"+IntegerToString(i),
                StringFormat("%s %s -- %s",mark,fw.gates[i].name,fw.gates[i].reason),x,y,gc);
      y+=lineH;
     }
  }

void DashLabel(const string key,const string text,const int x,const int y,
                const color clr,const bool bold=false)
  {
   string name=InpObjectPrefix+"Dash_"+key;
   if(ObjectFind(0,name)<0)
     {
      ObjectCreate(0,name,OBJ_LABEL,0,0,0);
      ObjectSetInteger(0,name,OBJPROP_CORNER,CORNER_LEFT_UPPER);
      ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,name,OBJPROP_HIDDEN,true);
      ObjectSetString(0,name,OBJPROP_FONT,"Consolas");
     }
   ObjectSetInteger(0,name,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,name,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,name,OBJPROP_FONTSIZE,bold?9:8);
   ObjectSetInteger(0,name,OBJPROP_COLOR,clr);
   ObjectSetString(0,name,OBJPROP_TEXT,text);
  }

string MCS_Repeat(const string s,const int n)
  {
   string r="";
   for(int i=0;i<n;i++) r+=s;
   return r;
  }
