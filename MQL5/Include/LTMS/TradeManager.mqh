//+------------------------------------------------------------------+
//| TradeManager.mqh                                                 |
//| Risk-based position sizing and trade execution. TP1/TP2/TP3 from |
//| the master prompt's output contract are realized as up to three  |
//| separate legs (equal size) sharing one stop loss, since a single |
//| MT5 position only carries one take-profit.                       |
//+------------------------------------------------------------------+
#ifndef LTMS_TRADEMANAGER_MQH
#define LTMS_TRADEMANAGER_MQH

#include <Trade\Trade.mqh>
#include "Types.mqh"

double LTMS_NormalizeVolume(const string symbol,const double lots)
  {
   double minVol = SymbolInfoDouble(symbol,SYMBOL_VOLUME_MIN);
   double maxVol = SymbolInfoDouble(symbol,SYMBOL_VOLUME_MAX);
   double step   = SymbolInfoDouble(symbol,SYMBOL_VOLUME_STEP);
   if(step<=0.0) step=minVol;

   double normalized = MathFloor(lots/step)*step;
   normalized = MathMax(minVol,MathMin(maxVol,normalized));

   int stepDigits=0;
   double s=step;
   while(s<0.999999 && stepDigits<8) { s*=10.0; stepDigits++; }
   return NormalizeDouble(normalized,stepDigits);
  }

//+------------------------------------------------------------------+
//| Total position size across all legs, sized so that a full stop-  |
//| out loses exactly riskPercent of account equity.                 |
//+------------------------------------------------------------------+
double LTMS_CalcLotSize(const string symbol,const double riskPercent,
                         const double entry,const double sl)
  {
   double slDistance = MathAbs(entry-sl);
   if(slDistance<=0.0) return 0.0;

   double equity    = AccountInfoDouble(ACCOUNT_EQUITY);
   double riskMoney = equity*(riskPercent/100.0);

   double tickValue = SymbolInfoDouble(symbol,SYMBOL_TRADE_TICK_VALUE);
   double tickSize  = SymbolInfoDouble(symbol,SYMBOL_TRADE_TICK_SIZE);
   if(tickSize<=0.0 || tickValue<=0.0) return 0.0;

   double valuePerUnitMove = tickValue/tickSize; // account-currency value of a 1.0 price move, 1 lot
   double lossPerLot = slDistance*valuePerUnitMove;
   if(lossPerLot<=0.0) return 0.0;

   return LTMS_NormalizeVolume(symbol,riskMoney/lossPerLot);
  }

//+------------------------------------------------------------------+
//| Safety guard: checks the LLM-provided SL/TP against current      |
//| market price and the broker's minimum stop distance BEFORE any   |
//| order is sent. The LLM's "entry" field is advisory only -- these |
//| are market orders, filled at the live Ask/Bid, so SL/TP must be  |
//| validated against the live price, not the LLM's stale entry.     |
//+------------------------------------------------------------------+
bool LTMS_ValidateDecision(const string symbol,const TradeDecision &decision,string &reasonOut)
  {
   reasonOut="";
   int digits=(int)SymbolInfoInteger(symbol,SYMBOL_DIGITS);
   double point = SymbolInfoDouble(symbol,SYMBOL_POINT);
   double stopLevel = (double)SymbolInfoInteger(symbol,SYMBOL_TRADE_STOPS_LEVEL)*point;
   double ask = SymbolInfoDouble(symbol,SYMBOL_ASK);
   double bid = SymbolInfoDouble(symbol,SYMBOL_BID);

   if(decision.direction==DIR_BUY)
     {
      if(decision.sl<=0.0 || decision.sl>=bid-stopLevel)
        {
         reasonOut="BUY stop loss "+DoubleToString(decision.sl,digits)+" is not far enough below current bid "+DoubleToString(bid,digits);
         return false;
        }
      if(decision.tp1>0.0 && decision.tp1<=ask+stopLevel)
        {
         reasonOut="BUY take profit "+DoubleToString(decision.tp1,digits)+" is not far enough above current ask "+DoubleToString(ask,digits);
         return false;
        }
     }
   else if(decision.direction==DIR_SELL)
     {
      if(decision.sl<=0.0 || decision.sl<=ask+stopLevel)
        {
         reasonOut="SELL stop loss "+DoubleToString(decision.sl,digits)+" is not far enough above current ask "+DoubleToString(ask,digits);
         return false;
        }
      if(decision.tp1>0.0 && decision.tp1>=bid-stopLevel)
        {
         reasonOut="SELL take profit "+DoubleToString(decision.tp1,digits)+" is not far enough below current bid "+DoubleToString(bid,digits);
         return false;
        }
     }
   return true;
  }

//+------------------------------------------------------------------+
//| Opens up to 3 equal-size legs at TP1/TP2/TP3 sharing one SL.     |
//| Falls back to a single TP1-only leg if TP2/TP3 are 0 or the      |
//| split volume would fall below the broker's minimum lot.          |
//+------------------------------------------------------------------+
bool LTMS_ExecuteScaledTrade(CTrade &trade,const string symbol,const TradeDecision &decision,
                              const double riskPercent,const ulong magic,const string commentPrefix,
                              ulong &tickets[])
  {
   ArrayResize(tickets,0);
   if(decision.direction!=DIR_BUY && decision.direction!=DIR_SELL)
      return false;

   string validationReason;
   if(!LTMS_ValidateDecision(symbol,decision,validationReason))
     {
      Print("LTMS_ExecuteScaledTrade rejected: ",validationReason);
      return false;
     }

   double totalLots = LTMS_CalcLotSize(symbol,riskPercent,decision.entry,decision.sl);
   if(totalLots<=0.0)
      return false;

   double tps[3];
   tps[0]=decision.tp1; tps[1]=decision.tp2; tps[2]=decision.tp3;
   int legs=0;
   for(int i=0;i<3;i++) if(tps[i]>0.0) legs++;
   if(legs==0) legs=1;

   double minVol = SymbolInfoDouble(symbol,SYMBOL_VOLUME_MIN);
   double legLots = LTMS_NormalizeVolume(symbol,totalLots/legs);
   if(legLots<minVol)
     {
      legs=1;
      legLots=LTMS_NormalizeVolume(symbol,totalLots);
     }
   if(legLots<minVol)
      return false;

   trade.SetExpertMagicNumber(magic);
   bool anyFilled=false;

   for(int i=0;i<legs;i++)
     {
      double tp = (legs==1)? decision.tp1 : tps[i];
      string cmt = commentPrefix+"_L"+(string)(i+1);
      bool ok=false;
      if(decision.direction==DIR_BUY)
         ok=trade.Buy(legLots,symbol,0.0,decision.sl,tp,cmt);
      else
         ok=trade.Sell(legLots,symbol,0.0,decision.sl,tp,cmt);

      if(ok)
        {
         anyFilled=true;
         // Record the POSITION id (not the order ticket) so the journal can be joined against
         // OnTradeTransaction's closing deals later, which report DEAL_POSITION_ID -- an order
         // ticket and a deal ticket live in different id spaces and won't match directly.
         ulong positionId = trade.ResultDeal();
         if(HistoryDealSelect(trade.ResultDeal()))
            positionId = (ulong)HistoryDealGetInteger(trade.ResultDeal(),DEAL_POSITION_ID);
         int n=ArraySize(tickets);
         ArrayResize(tickets,n+1);
         tickets[n]=positionId;
        }
     }
   return anyFilled;
  }

#endif // LTMS_TRADEMANAGER_MQH
