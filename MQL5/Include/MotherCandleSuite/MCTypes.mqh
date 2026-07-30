//+------------------------------------------------------------------+
//| MCTypes.mqh                                                       |
//| Shared enums/structs for the Mother Candle Consolidation Suite.   |
//| Every module below reads/writes these plain snapshots so the      |
//| indicator (or any EA that iCustom's it) stays decoupled from how  |
//| each piece is computed -- same pattern as LTMS/Types.mqh.         |
//+------------------------------------------------------------------+
#ifndef MCS_TYPES_MQH
#define MCS_TYPES_MQH

//--- lifecycle of the active mother-candle range
enum ENUM_MC_STATE
  {
   MC_STATE_SEARCHING,      // not enough history to establish a mother candle yet
   MC_STATE_CONSOLIDATING,  // mother candle active, most recent closed bar still inside it
   MC_STATE_BROKEN_UP,      // most recent closed bar broke above the mother-candle high
   MC_STATE_BROKEN_DOWN     // most recent closed bar broke below the mother-candle low
  };

//--- state of a single remembered liquidity level
enum ENUM_SWEEP_STATE
  {
   SWEEP_UNTESTED,       // never approached since it formed -- still a live target
   SWEEP_TAKEN_BULLISH,  // price wicked below and closed back above -> sell-side liquidity grabbed
   SWEEP_TAKEN_BEARISH,  // price wicked above and closed back below -> buy-side liquidity grabbed
   SWEEP_CONSUMED        // price closed through it with continuation -- no longer a magnet
  };

enum ENUM_FIREWALL_VERDICT
  {
   FW_PERMIT,
   FW_DENY
  };

//--- one mother-candle consolidation snapshot
struct MotherCandleSnapshot
  {
   ENUM_MC_STATE state;
   datetime      motherTime;       // open time of the bar currently acting as the mother candle
   double        motherHigh;
   double        motherLow;
   int           fillingCount;     // consecutive closed candles whose BODY sat inside the range
   double        rangePoints;      // (motherHigh-motherLow) in points
   bool          breakoutBullish;  // true only on the bar the breakout occurred
   bool          breakoutBearish;
   datetime      breakoutTime;
  };

//--- one remembered liquidity level, sourced from a past mother-candle edge
struct LiquidityMemoryLevel
  {
   double           price;
   datetime         formedTime;    // when this level was registered (mother-candle edge time)
   bool             isHighSide;    // true = buy-side/resistance pool, false = sell-side/support pool
   ENUM_SWEEP_STATE state;
   datetime         stateTime;     // when the state last changed
  };

//--- volatility budget gauge snapshot
struct VolatilityBudgetSnapshot
  {
   double atr;            // reference ATR, one closed bar back
   double sessionRange;   // high-low of the current broker day so far
   double budget;         // expected range for the day  = atr * multiplier
   double usedPct;        // sessionRange / budget * 100, clamped to [0,200]
   bool   exhausted;      // usedPct at/above the exhaustion threshold
  };

//--- one firewall gate's individual verdict
struct FirewallGate
  {
   string                 name;
   ENUM_FIREWALL_VERDICT  verdict;
   string                 reason;
  };

//--- overall trade-permission firewall snapshot: PERMIT only if every gate permits
struct FirewallSnapshot
  {
   ENUM_FIREWALL_VERDICT overall;
   int                   gateCount;
   FirewallGate          gates[8];
   string                summary;
  };

#endif // MCS_TYPES_MQH
