//+------------------------------------------------------------------+
//|                                        SpeedRiskManager_MT5.mq5  |
//|                             Ultra-Fast Trading & Risk Assistant  |
//|                                  Copyright 2026, Antigravity AI  |
//+------------------------------------------------------------------+
#property copyright   "Copyright 2026, Antigravity AI"
#property link        "https://github.com/trade"
#property version     "1.00"
#property description "Ultra-fast, zero-lag risk management panel for MetaTrader 5."
#property description "Features: Drag-and-drop lines, live lot calculation, 1-click execution, Break-Even & Partial Close."

#include <Trade\Trade.mqh>
#include <Trade\PositionInfo.mqh>
#include <Trade\SymbolInfo.mqh>

//+------------------------------------------------------------------+
//| ENUMS                                                            |
//+------------------------------------------------------------------+
enum ENUM_RISK_MODE
  {
   RISK_PERCENT = 0, // Risk in Percent (%) of Balance
   RISK_CASH    = 1  // Risk in Fixed Cash ($)
  };

//+------------------------------------------------------------------+
//| INPUT PARAMETERS                                                 |
//+------------------------------------------------------------------+
input group "=== Risk Settings ==="
input ENUM_RISK_MODE InpRiskMode        = RISK_PERCENT; // Calculation Mode
input double         InpDefaultRisk     = 1.0;          // Default Risk (% or $)
input double         InpDefaultRR       = 2.0;          // Default Risk:Reward Ratio
input double         InpDefaultSLPoints = 200;          // Default SL Distance (in Points)
input double         InpBEOffsetPoints  = 20;           // Break-Even Offset (in Points)

input group "=== Execution & Filter ==="
input ulong          InpMagicNumber     = 998877;       // Magic Number
input ulong          InpSlippage        = 10;           // Allowed Slippage (Points)
input bool           InpOnlyCurrentSym  = true;         // Manage Only Current Symbol

input group "=== Panel Design & Colors ==="
input color          InpBgColor         = C'26,30,42';   // Panel Background
input color          InpBorderColor     = C'48,54,68';   // Border Color
input color          InpTextColor       = clrWhite;      // Main Text Color
input color          InpAccentColor     = C'255,216,77'; // Accent / Gold Color
input color          InpBuyColor        = C'8,153,129';  // Buy Button Green
input color          InpSellColor       = C'242,54,69';  // Sell Button Red
input color          InpLineEntryColor  = C'0,180,216';  // Entry Line Color
input color          InpLineSLColor     = C'242,54,69';  // Stop Loss Line Color
input color          InpLineTPColor     = C'8,153,129';  // Take Profit Line Color

//+------------------------------------------------------------------+
//| CONSTANTS & PREFIXES                                             |
//+------------------------------------------------------------------+
#define PREFIX "SRM_"
#define LINE_ENTRY  (PREFIX + "Line_Entry")
#define LINE_SL     (PREFIX + "Line_SL")
#define LINE_TP     (PREFIX + "Line_TP")

//+------------------------------------------------------------------+
//| GLOBAL OBJECTS                                                   |
//+------------------------------------------------------------------+
CTrade         m_trade;
CPositionInfo  m_position;
CSymbolInfo    m_symbol;

// Internal state variables
double   g_currentRisk       = 1.0;
ENUM_RISK_MODE g_riskMode    = RISK_PERCENT;
bool     g_linesVisible      = true;
bool     g_isPendingMode     = false;

// Geometry coordinates for draggable panel
int      g_panelX            = 20;
int      g_panelY            = 30;
int      g_panelW            = 240;
int      g_panelH            = 365;

// Dragging state for panel
bool     g_panelDragging     = false;
int      g_dragOffsetX       = 0;
int      g_dragOffsetY       = 0;

// Calculated trade metrics
double   g_calcLot           = 0.01;
double   g_calcRiskMoney     = 0.0;
double   g_calcRewardMoney   = 0.0;
double   g_calcRRRatio       = 0.0;

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
  {
   if(!m_symbol.Name(_Symbol))
     {
      Print("Error: Could not initialize symbol: ", _Symbol);
      return INIT_FAILED;
     }

   // Configure trade instance
   m_trade.SetExpertMagicNumber(InpMagicNumber);
   m_trade.SetDeviationInPoints(InpSlippage);
   m_trade.SetTypeFillingBySymbol(_Symbol);

   g_currentRisk = InpDefaultRisk;
   g_riskMode    = InpRiskMode;

   // Create UI and chart lines
   CreatePanel();
   InitLines();
   UpdateCalculations();

   ChartSetInteger(0, CHART_EVENT_OBJECT_DRAG, true);
   ChartRedraw(0);

   Print("⚡ SpeedRiskManager MT5 initialized successfully!");
   return INIT_SUCCEEDED;
  }

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   DeleteAllObjects();
   ChartRedraw(0);
   Print("SpeedRiskManager MT5 removed.");
  }

//+------------------------------------------------------------------+
//| Expert tick function (Keep ultra-lightweight!)                   |
//+------------------------------------------------------------------+
void OnTick()
  {
   m_symbol.RefreshRates();

   // If not in pending mode, keep entry line aligned with current market price
   if(g_linesVisible && !g_isPendingMode)
     {
      double curAsk = m_symbol.Ask();
      double entryPrice = ObjectGetDouble(0, LINE_ENTRY, OBJPROP_PRICE);
      
      // Update entry line only if price shifted significantly (throttled)
      if(MathAbs(entryPrice - curAsk) > 2 * _Point)
        {
         ObjectSetDouble(0, LINE_ENTRY, OBJPROP_PRICE, curAsk);
         UpdateCalculations();
        }
     }

   // Update live spread display on panel
   UpdateSpreadDisplay();
  }

//+------------------------------------------------------------------+
//| ChartEvent function (Zero-lag event handling)                    |
//+------------------------------------------------------------------+
void OnChartEvent(const int id,
                  const long &lparam,
                  const double &dparam,
                  const string &sparam)
  {
   // 1. Line dragging event
   if(id == CHARTEVENT_OBJECT_DRAG)
     {
      if(sparam == LINE_ENTRY || sparam == LINE_SL || sparam == LINE_TP)
        {
         if(sparam == LINE_ENTRY)
           {
            // If user manually moves the entry line, switch to Pending mode
            g_isPendingMode = true;
            UpdatePendingButtonUI();
           }
         UpdateCalculations();
         ChartRedraw(0);
        }
     }

   // 2. Button clicks
   else if(id == CHARTEVENT_OBJECT_CLICK)
     {
      HandleButtonClick(sparam);
      ChartRedraw(0);
     }

   // 3. Panel dragging logic
   else if(id == CHARTEVENT_MOUSE_MOVE)
     {
      int mouseX = (int)lparam;
      int mouseY = (int)dparam;
      uint mouseBtn = (uint)sparam;

      bool leftPressed = (mouseBtn & 1) == 1;

      if(leftPressed && !g_panelDragging)
        {
         // Check if clicked inside header bar
         if(mouseX >= g_panelX && mouseX <= g_panelX + g_panelW &&
            mouseY >= g_panelY && mouseY <= g_panelY + 28)
           {
            g_panelDragging = true;
            g_dragOffsetX   = mouseX - g_panelX;
            g_dragOffsetY   = mouseY - g_panelY;
           }
        }
      else if(leftPressed && g_panelDragging)
        {
         g_panelX = mouseX - g_dragOffsetX;
         g_panelY = mouseY - g_dragOffsetY;

         // Ensure within chart boundaries
         if(g_panelX < 5) g_panelX = 5;
         if(g_panelY < 5) g_panelY = 5;

         MovePanel();
         ChartRedraw(0);
        }
      else if(!leftPressed && g_panelDragging)
        {
         g_panelDragging = false;
        }
     }
  }

//+------------------------------------------------------------------+
//| CREATE PANEL UI                                                  |
//+------------------------------------------------------------------+
void CreatePanel()
  {
   // Main Card background
   CreateRectLabel(PREFIX + "Bg", g_panelX, g_panelY, g_panelW, g_panelH, InpBgColor, InpBorderColor, 1);

   // Header Bar
   CreateRectLabel(PREFIX + "Header", g_panelX, g_panelY, g_panelW, 28, C'35,40,56', InpBorderColor, 1);
   CreateLabel(PREFIX + "Title", "⚡ SPEED RISK MANAGER", g_panelX + 12, g_panelY + 6, InpAccentColor, 9, true);

   int y = g_panelY + 36;

   // Risk Selector label
   CreateLabel(PREFIX + "LblRisk", "RISK SIZE: 1.0%", g_panelX + 12, y, C'160,170,190', 8, true);
   
   // Quick Risk Buttons
   int btnW = 38;
   int btnH = 22;
   int startX = g_panelX + 12;
   CreateButton(PREFIX + "Btn_R05", "0.5%", startX, y + 16, btnW, btnH, C'40,46,64', InpTextColor, 8);
   CreateButton(PREFIX + "Btn_R10", "1.0%", startX + 42, y + 16, btnW, btnH, C'40,46,64', InpTextColor, 8);
   CreateButton(PREFIX + "Btn_R20", "2.0%", startX + 84, y + 16, btnW, btnH, C'40,46,64', InpTextColor, 8);
   CreateButton(PREFIX + "Btn_R30", "3.0%", startX + 126, y + 16, btnW, btnH, C'40,46,64', InpTextColor, 8);
   CreateButton(PREFIX + "Btn_Mode", (g_riskMode == RISK_PERCENT ? "%" : "$"), startX + 172, y + 16, 44, btnH, InpAccentColor, C'20,20,20', 8);

   y += 46;

   // Info Box Display
   CreateRectLabel(PREFIX + "InfoBox", g_panelX + 12, y, g_panelW - 24, 94, C'18,21,30', InpBorderColor, 1);
   
   CreateLabel(PREFIX + "Lbl_CalcLotHeader", "CALCULATED VOLUME", g_panelX + 20, y + 6, C'140,150,170', 8, false);
   CreateLabel(PREFIX + "Val_Lot", "0.00 Lots", g_panelX + 20, y + 20, InpAccentColor, 14, true);

   CreateLabel(PREFIX + "Lbl_RiskAmt", "Risk: $0.00", g_panelX + 20, y + 50, C'230,100,100', 8, true);
   CreateLabel(PREFIX + "Lbl_RewardAmt", "Reward: $0.00", g_panelX + 20, y + 66, C'100,220,150', 8, true);

   CreateLabel(PREFIX + "Lbl_RR", "R:R = 1 : 2.0", g_panelX + 130, y + 50, clrWhite, 8, true);
   CreateLabel(PREFIX + "Lbl_Spread", "Spread: 0", g_panelX + 130, y + 66, C'180,180,180', 8, false);

   y += 104;

   // Order Placement Buttons (BUY & SELL)
   int tradeBtnW = (g_panelW - 28) / 2;
   CreateButton(PREFIX + "Btn_BUY", "BUY", g_panelX + 12, y, tradeBtnW, 36, InpBuyColor, clrWhite, 10, true);
   CreateButton(PREFIX + "Btn_SELL", "SELL", g_panelX + 16 + tradeBtnW, y, tradeBtnW, 36, InpSellColor, clrWhite, 10, true);

   y += 42;

   // Utility Controls (Lines Toggle & Mode Toggle)
   int utilBtnW = (g_panelW - 28) / 2;
   CreateButton(PREFIX + "Btn_ToggleLines", "LINES: ON", g_panelX + 12, y, utilBtnW, 24, C'45,52,72', clrWhite, 8);
   CreateButton(PREFIX + "Btn_ResetLines", "RESET LINES", g_panelX + 16 + utilBtnW, y, utilBtnW, 24, C'45,52,72', clrWhite, 8);

   y += 30;

   // Position Management Section (Break-Even, Partial Close, Close All)
   int mgtBtnW = (g_panelW - 32) / 3;
   CreateButton(PREFIX + "Btn_BE", "B.EVEN", g_panelX + 12, y, mgtBtnW, 26, C'50,60,82', clrWhite, 8);
   CreateButton(PREFIX + "Btn_CloseHalf", "CLOSE 50%", g_panelX + 16 + mgtBtnW, y, mgtBtnW, 26, C'80,65,45', clrWhite, 7);
   CreateButton(PREFIX + "Btn_CloseAll", "CLOSE ALL", g_panelX + 20 + (2 * mgtBtnW), y, mgtBtnW, 26, C'110,40,40', clrWhite, 7);

   y += 32;

   // Status / Error bar
   CreateLabel(PREFIX + "StatusBar", "Ready to trade.", g_panelX + 12, y, C'130,140,160', 8, false);
  }

//+------------------------------------------------------------------+
//| MOVE PANEL COORDINATES                                           |
//+------------------------------------------------------------------+
void MovePanel()
  {
   ObjectSetInteger(0, PREFIX + "Bg", OBJPROP_XDISTANCE, g_panelX);
   ObjectSetInteger(0, PREFIX + "Bg", OBJPROP_YDISTANCE, g_panelY);

   ObjectSetInteger(0, PREFIX + "Header", OBJPROP_XDISTANCE, g_panelX);
   ObjectSetInteger(0, PREFIX + "Header", OBJPROP_YDISTANCE, g_panelY);
   ObjectSetInteger(0, PREFIX + "Title", OBJPROP_XDISTANCE, g_panelX + 12);
   ObjectSetInteger(0, PREFIX + "Title", OBJPROP_YDISTANCE, g_panelY + 6);

   int y = g_panelY + 36;
   ObjectSetInteger(0, PREFIX + "LblRisk", OBJPROP_XDISTANCE, g_panelX + 12);
   ObjectSetInteger(0, PREFIX + "LblRisk", OBJPROP_YDISTANCE, y);

   int startX = g_panelX + 12;
   ObjectSetInteger(0, PREFIX + "Btn_R05", OBJPROP_XDISTANCE, startX);
   ObjectSetInteger(0, PREFIX + "Btn_R05", OBJPROP_YDISTANCE, y + 16);
   ObjectSetInteger(0, PREFIX + "Btn_R10", OBJPROP_XDISTANCE, startX + 42);
   ObjectSetInteger(0, PREFIX + "Btn_R10", OBJPROP_YDISTANCE, y + 16);
   ObjectSetInteger(0, PREFIX + "Btn_R20", OBJPROP_XDISTANCE, startX + 84);
   ObjectSetInteger(0, PREFIX + "Btn_R20", OBJPROP_YDISTANCE, y + 16);
   ObjectSetInteger(0, PREFIX + "Btn_R30", OBJPROP_XDISTANCE, startX + 126);
   ObjectSetInteger(0, PREFIX + "Btn_R30", OBJPROP_YDISTANCE, y + 16);
   ObjectSetInteger(0, PREFIX + "Btn_Mode", OBJPROP_XDISTANCE, startX + 172);
   ObjectSetInteger(0, PREFIX + "Btn_Mode", OBJPROP_YDISTANCE, y + 16);

   y += 46;
   ObjectSetInteger(0, PREFIX + "InfoBox", OBJPROP_XDISTANCE, g_panelX + 12);
   ObjectSetInteger(0, PREFIX + "InfoBox", OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, PREFIX + "Lbl_CalcLotHeader", OBJPROP_XDISTANCE, g_panelX + 20);
   ObjectSetInteger(0, PREFIX + "Lbl_CalcLotHeader", OBJPROP_YDISTANCE, y + 6);
   ObjectSetInteger(0, PREFIX + "Val_Lot", OBJPROP_XDISTANCE, g_panelX + 20);
   ObjectSetInteger(0, PREFIX + "Val_Lot", OBJPROP_YDISTANCE, y + 20);
   ObjectSetInteger(0, PREFIX + "Lbl_RiskAmt", OBJPROP_XDISTANCE, g_panelX + 20);
   ObjectSetInteger(0, PREFIX + "Lbl_RiskAmt", OBJPROP_YDISTANCE, y + 50);
   ObjectSetInteger(0, PREFIX + "Lbl_RewardAmt", OBJPROP_XDISTANCE, g_panelX + 20);
   ObjectSetInteger(0, PREFIX + "Lbl_RewardAmt", OBJPROP_YDISTANCE, y + 66);
   ObjectSetInteger(0, PREFIX + "Lbl_RR", OBJPROP_XDISTANCE, g_panelX + 130);
   ObjectSetInteger(0, PREFIX + "Lbl_RR", OBJPROP_YDISTANCE, y + 50);
   ObjectSetInteger(0, PREFIX + "Lbl_Spread", OBJPROP_XDISTANCE, g_panelX + 130);
   ObjectSetInteger(0, PREFIX + "Lbl_Spread", OBJPROP_YDISTANCE, y + 66);

   y += 104;
   int tradeBtnW = (g_panelW - 28) / 2;
   ObjectSetInteger(0, PREFIX + "Btn_BUY", OBJPROP_XDISTANCE, g_panelX + 12);
   ObjectSetInteger(0, PREFIX + "Btn_BUY", OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, PREFIX + "Btn_SELL", OBJPROP_XDISTANCE, g_panelX + 16 + tradeBtnW);
   ObjectSetInteger(0, PREFIX + "Btn_SELL", OBJPROP_YDISTANCE, y);

   y += 42;
   int utilBtnW = (g_panelW - 28) / 2;
   ObjectSetInteger(0, PREFIX + "Btn_ToggleLines", OBJPROP_XDISTANCE, g_panelX + 12);
   ObjectSetInteger(0, PREFIX + "Btn_ToggleLines", OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, PREFIX + "Btn_ResetLines", OBJPROP_XDISTANCE, g_panelX + 16 + utilBtnW);
   ObjectSetInteger(0, PREFIX + "Btn_ResetLines", OBJPROP_YDISTANCE, y);

   y += 30;
   int mgtBtnW = (g_panelW - 32) / 3;
   ObjectSetInteger(0, PREFIX + "Btn_BE", OBJPROP_XDISTANCE, g_panelX + 12);
   ObjectSetInteger(0, PREFIX + "Btn_BE", OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, PREFIX + "Btn_CloseHalf", OBJPROP_XDISTANCE, g_panelX + 16 + mgtBtnW);
   ObjectSetInteger(0, PREFIX + "Btn_CloseHalf", OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, PREFIX + "Btn_CloseAll", OBJPROP_XDISTANCE, g_panelX + 20 + (2 * mgtBtnW));
   ObjectSetInteger(0, PREFIX + "Btn_CloseAll", OBJPROP_YDISTANCE, y);

   y += 32;
   ObjectSetInteger(0, PREFIX + "StatusBar", OBJPROP_XDISTANCE, g_panelX + 12);
   ObjectSetInteger(0, PREFIX + "StatusBar", OBJPROP_YDISTANCE, y);
  }

//+------------------------------------------------------------------+
//| INITIALIZE DRAGGABLE CHART LINES                                 |
//+------------------------------------------------------------------+
void InitLines()
  {
   m_symbol.RefreshRates();
   double ask = m_symbol.Ask();

   double slDistance = InpDefaultSLPoints * _Point;
   double tpDistance = slDistance * InpDefaultRR;

   double entryPrice = ask;
   double slPrice    = NormalizeDouble(entryPrice - slDistance, _Digits);
   double tpPrice    = NormalizeDouble(entryPrice + tpDistance, _Digits);

   // Create or update Entry line
   CreateHLine(LINE_ENTRY, entryPrice, InpLineEntryColor, STYLE_DASH, 1, "Entry Line");
   CreateHLine(LINE_SL, slPrice, InpLineSLColor, STYLE_SOLID, 2, "Stop Loss Line");
   CreateHLine(LINE_TP, tpPrice, InpLineTPColor, STYLE_SOLID, 2, "Take Profit Line");
  }

//+------------------------------------------------------------------+
//| UPDATE CALCULATIONS (LOT SIZE, RISK $, REWARD $, R:R)             |
//+------------------------------------------------------------------+
void UpdateCalculations()
  {
   double entryPrice = ObjectGetDouble(0, LINE_ENTRY, OBJPROP_PRICE);
   double slPrice    = ObjectGetDouble(0, LINE_SL, OBJPROP_PRICE);
   double tpPrice    = ObjectGetDouble(0, LINE_TP, OBJPROP_PRICE);

   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   if(balance <= 0) balance = AccountInfoDouble(ACCOUNT_EQUITY);

   // 1. Calculate Risk Amount ($)
   if(g_riskMode == RISK_PERCENT)
      g_calcRiskMoney = balance * (g_currentRisk / 100.0);
   else
      g_calcRiskMoney = g_currentRisk;

   // 2. Distance to Stop Loss
   double slDistance = MathAbs(entryPrice - slPrice);
   double tpDistance = MathAbs(tpPrice - entryPrice);

   if(slDistance > 0)
     {
      double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
      double point     = SymbolInfoDouble(_Symbol, SYMBOL_POINT);

      if(tickSize <= 0)  tickSize = point;
      if(tickValue <= 0) tickValue = 1.0;

      // Money lost per 1.0 lot for this SL distance
      double lossPerOneLot = (slDistance / tickSize) * tickValue;

      if(lossPerOneLot > 0)
        {
         double rawLot = g_calcRiskMoney / lossPerOneLot;

         // Normalize volume to broker requirements
         double minLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
         double maxLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
         double lotStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);

         g_calcLot = MathFloor(rawLot / lotStep) * lotStep;
         if(g_calcLot < minLot) g_calcLot = minLot;
         if(g_calcLot > maxLot) g_calcLot = maxLot;
        }

      // Expected reward in cash
      double winPerOneLot = (tpDistance / tickSize) * tickValue;
      g_calcRewardMoney = g_calcLot * winPerOneLot;

      // Risk : Reward ratio
      if(slDistance > 0)
         g_calcRRRatio = tpDistance / slDistance;
      else
         g_calcRRRatio = 0.0;
     }

   // Update Panel Text Elements
   ObjectSetString(0, PREFIX + "Val_Lot", OBJPROP_TEXT, DoubleToString(g_calcLot, 2) + " Lots");
   ObjectSetString(0, PREFIX + "Lbl_RiskAmt", OBJPROP_TEXT, "Risk: $" + DoubleToString(g_calcRiskMoney, 2));
   ObjectSetString(0, PREFIX + "Lbl_RewardAmt", OBJPROP_TEXT, "Reward: $" + DoubleToString(g_calcRewardMoney, 2));
   ObjectSetString(0, PREFIX + "Lbl_RR", OBJPROP_TEXT, "R:R = 1 : " + DoubleToString(g_calcRRRatio, 1));
  }

//+------------------------------------------------------------------+
//| UPDATE SPREAD DISPLAY                                            |
//+------------------------------------------------------------------+
void UpdateSpreadDisplay()
  {
   long spread = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   ObjectSetString(0, PREFIX + "Lbl_Spread", OBJPROP_TEXT, "Spread: " + IntegerToString(spread));
  }

//+------------------------------------------------------------------+
//| HANDLE BUTTON CLICKS                                             |
//+------------------------------------------------------------------+
void HandleButtonClick(string btnName)
  {
   // Quick Risk Buttons
   if(btnName == PREFIX + "Btn_R05")
     {
      g_currentRisk = 0.5;
      UpdateRiskUI();
     }
   else if(btnName == PREFIX + "Btn_R10")
     {
      g_currentRisk = 1.0;
      UpdateRiskUI();
     }
   else if(btnName == PREFIX + "Btn_R20")
     {
      g_currentRisk = 2.0;
      UpdateRiskUI();
     }
   else if(btnName == PREFIX + "Btn_R30")
     {
      g_currentRisk = 3.0;
      UpdateRiskUI();
     }
   else if(btnName == PREFIX + "Btn_Mode")
     {
      g_riskMode = (g_riskMode == RISK_PERCENT ? RISK_CASH : RISK_PERCENT);
      ObjectSetString(0, PREFIX + "Btn_Mode", OBJPROP_TEXT, (g_riskMode == RISK_PERCENT ? "%" : "$"));
      UpdateRiskUI();
     }

   // BUY Execution
   else if(btnName == PREFIX + "Btn_BUY")
     {
      ExecuteTrade(ORDER_TYPE_BUY);
     }

   // SELL Execution
   else if(btnName == PREFIX + "Btn_SELL")
     {
      ExecuteTrade(ORDER_TYPE_SELL);
     }

   // Toggle Chart Lines
   else if(btnName == PREFIX + "Btn_ToggleLines")
     {
      g_linesVisible = !g_linesVisible;
      ObjectSetInteger(0, LINE_ENTRY, OBJPROP_TIMEFRAMES, g_linesVisible ? OBJ_ALL_PERIODS : OBJ_NO_PERIODS);
      ObjectSetInteger(0, LINE_SL, OBJPROP_TIMEFRAMES, g_linesVisible ? OBJ_ALL_PERIODS : OBJ_NO_PERIODS);
      ObjectSetInteger(0, LINE_TP, OBJPROP_TIMEFRAMES, g_linesVisible ? OBJ_ALL_PERIODS : OBJ_NO_PERIODS);
      ObjectSetString(0, PREFIX + "Btn_ToggleLines", OBJPROP_TEXT, g_linesVisible ? "LINES: ON" : "LINES: OFF");
     }

   // Reset Chart Lines near price
   else if(btnName == PREFIX + "Btn_ResetLines")
     {
      g_isPendingMode = false;
      UpdatePendingButtonUI();
      InitLines();
      UpdateCalculations();
      SetStatus("Lines reset to current price.");
     }

   // Break-Even / Risk Free
   else if(btnName == PREFIX + "Btn_BE")
     {
      ApplyBreakEven();
     }

   // Close 50% Volume
   else if(btnName == PREFIX + "Btn_CloseHalf")
     {
      ApplyPartialClose(50.0);
     }

   // Close All Positions on this symbol
   else if(btnName == PREFIX + "Btn_CloseAll")
     {
      ApplyCloseAll();
     }
  }

//+------------------------------------------------------------------+
//| EXECUTE TRADE (MARKET OR PENDING)                                |
//+------------------------------------------------------------------+
void ExecuteTrade(ENUM_ORDER_TYPE orderType)
  {
   m_symbol.RefreshRates();
   double entryPrice = ObjectGetDouble(0, LINE_ENTRY, OBJPROP_PRICE);
   double slPrice    = ObjectGetDouble(0, LINE_SL, OBJPROP_PRICE);
   double tpPrice    = ObjectGetDouble(0, LINE_TP, OBJPROP_PRICE);

   if(g_calcLot <= 0)
     {
      SetStatus("Error: Calculated volume is 0!");
      return;
     }

   double curAsk = m_symbol.Ask();
   double curBid = m_symbol.Bid();

   // Validation for Stop Loss placement
   if(orderType == ORDER_TYPE_BUY && slPrice >= entryPrice)
     {
      SetStatus("Error: For BUY, SL must be below Entry!");
      return;
     }
   if(orderType == ORDER_TYPE_SELL && slPrice <= entryPrice)
     {
      SetStatus("Error: For SELL, SL must be above Entry!");
      return;
     }

   // Check if this is a Market Execution or a Pending Order
   bool isMarket = !g_isPendingMode;

   if(isMarket)
     {
      if(orderType == ORDER_TYPE_BUY)
        {
         if(m_trade.Buy(g_calcLot, _Symbol, curAsk, slPrice, tpPrice, "SpeedRiskManager"))
            SetStatus("BUY order placed successfully!");
         else
            SetStatus("BUY failed: " + IntegerToString(m_trade.ResultRetcode()));
        }
      else
        {
         if(m_trade.Sell(g_calcLot, _Symbol, curBid, slPrice, tpPrice, "SpeedRiskManager"))
            SetStatus("SELL order placed successfully!");
         else
            SetStatus("SELL failed: " + IntegerToString(m_trade.ResultRetcode()));
        }
     }
   else
     {
      // PENDING ORDER EXECUTION
      if(orderType == ORDER_TYPE_BUY)
        {
         if(entryPrice < curAsk)
           {
            // Buy Limit
            if(m_trade.BuyLimit(g_calcLot, entryPrice, _Symbol, slPrice, tpPrice, 0, 0, "SpeedRiskManager"))
               SetStatus("Buy Limit set at " + DoubleToString(entryPrice, _Digits));
            else
               SetStatus("Buy Limit failed: " + IntegerToString(m_trade.ResultRetcode()));
           }
         else
           {
            // Buy Stop
            if(m_trade.BuyStop(g_calcLot, entryPrice, _Symbol, slPrice, tpPrice, 0, 0, "SpeedRiskManager"))
               SetStatus("Buy Stop set at " + DoubleToString(entryPrice, _Digits));
            else
               SetStatus("Buy Stop failed: " + IntegerToString(m_trade.ResultRetcode()));
           }
        }
      else
        {
         if(entryPrice > curBid)
           {
            // Sell Limit
            if(m_trade.SellLimit(g_calcLot, entryPrice, _Symbol, slPrice, tpPrice, 0, 0, "SpeedRiskManager"))
               SetStatus("Sell Limit set at " + DoubleToString(entryPrice, _Digits));
            else
               SetStatus("Sell Limit failed: " + IntegerToString(m_trade.ResultRetcode()));
           }
         else
           {
            // Sell Stop
            if(m_trade.SellStop(g_calcLot, entryPrice, _Symbol, slPrice, tpPrice, 0, 0, "SpeedRiskManager"))
               SetStatus("Sell Stop set at " + DoubleToString(entryPrice, _Digits));
            else
               SetStatus("Sell Stop failed: " + IntegerToString(m_trade.ResultRetcode()));
           }
        }
     }
  }

//+------------------------------------------------------------------+
//| APPLY BREAK-EVEN TO OPEN POSITIONS                               |
//+------------------------------------------------------------------+
void ApplyBreakEven()
  {
   int modifiedCount = 0;
   double offset = InpBEOffsetPoints * _Point;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      if(m_position.SelectByIndex(i))
        {
         if(InpOnlyCurrentSym && m_position.Symbol() != _Symbol) continue;
         if(InpMagicNumber > 0 && m_position.Magic() != InpMagicNumber) continue;

         double openPrice = m_position.PriceOpen();
         double curSL     = m_position.StopLoss();
         double curTP     = m_position.TakeProfit();
         double curPrice  = m_position.PriceCurrent();

         if(m_position.PositionType() == POSITION_TYPE_BUY)
           {
            double newSL = NormalizeDouble(openPrice + offset, _Digits);
            if(curPrice > newSL && (curSL < newSL || curSL == 0))
              {
               if(m_trade.PositionModify(m_position.Ticket(), newSL, curTP))
                  modifiedCount++;
              }
           }
         else if(m_position.PositionType() == POSITION_TYPE_SELL)
           {
            double newSL = NormalizeDouble(openPrice - offset, _Digits);
            if(curPrice < newSL && (curSL > newSL || curSL == 0))
              {
               if(m_trade.PositionModify(m_position.Ticket(), newSL, curTP))
                  modifiedCount++;
              }
           }
        }
     }

   SetStatus("Break-Even applied to " + IntegerToString(modifiedCount) + " trade(s).");
  }

//+------------------------------------------------------------------+
//| APPLY PARTIAL CLOSE (PERCENTAGE)                                 |
//+------------------------------------------------------------------+
void ApplyPartialClose(double percent)
  {
   int closedCount = 0;
   double lotStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double minLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      if(m_position.SelectByIndex(i))
        {
         if(InpOnlyCurrentSym && m_position.Symbol() != _Symbol) continue;
         if(InpMagicNumber > 0 && m_position.Magic() != InpMagicNumber) continue;

         double curVolume = m_position.Volume();
         double closeVolume = MathFloor((curVolume * (percent / 100.0)) / lotStep) * lotStep;

         if(closeVolume >= minLot && closeVolume < curVolume)
           {
            if(m_trade.PositionClosePartial(m_position.Ticket(), closeVolume))
               closedCount++;
           }
        }
     }

   SetStatus("Closed 50% on " + IntegerToString(closedCount) + " position(s).");
  }

//+------------------------------------------------------------------+
//| APPLY CLOSE ALL POSITIONS                                        |
//+------------------------------------------------------------------+
void ApplyCloseAll()
  {
   int closedCount = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      if(m_position.SelectByIndex(i))
        {
         if(InpOnlyCurrentSym && m_position.Symbol() != _Symbol) continue;
         if(InpMagicNumber > 0 && m_position.Magic() != InpMagicNumber) continue;

         if(m_trade.PositionClose(m_position.Ticket()))
            closedCount++;
        }
     }
   SetStatus("Closed " + IntegerToString(closedCount) + " position(s).");
  }

//+------------------------------------------------------------------+
//| HELPER: UPDATE STATUS BAR                                        |
//+------------------------------------------------------------------+
void SetStatus(string message)
  {
   ObjectSetString(0, PREFIX + "StatusBar", OBJPROP_TEXT, message);
  }

void UpdateRiskUI()
  {
   ObjectSetString(0, PREFIX + "LblRisk", OBJPROP_TEXT, "RISK: " + DoubleToString(g_currentRisk, 1) + (g_riskMode == RISK_PERCENT ? "%" : "$"));
   UpdateCalculations();
  }

void UpdatePendingButtonUI()
  {
   if(g_isPendingMode)
      ObjectSetString(0, PREFIX + "Btn_ResetLines", OBJPROP_TEXT, "PENDING [ON]");
   else
      ObjectSetString(0, PREFIX + "Btn_ResetLines", OBJPROP_TEXT, "RESET LINES");
  }

//+------------------------------------------------------------------+
//| GUI PRIMITIVES CREATION HELPERS (FAST & CLEAN)                   |
//+------------------------------------------------------------------+
void CreateRectLabel(string name, int x, int y, int width, int height, color bgCol, color borderCol, int borderWidth)
  {
   ObjectCreate(0, name, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, width);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, height);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bgCol);
   ObjectSetInteger(0, name, OBJPROP_BORDER_COLOR, borderCol);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, borderWidth);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void CreateLabel(string name, string text, int x, int y, color textCol, int fontSize, bool bold = false)
  {
   ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_COLOR, textCol);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, fontSize);
   ObjectSetString(0, name, OBJPROP_FONT, bold ? "Segoe UI Bold" : "Segoe UI");
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void CreateButton(string name, string text, int x, int y, int width, int height, color bgCol, color textCol, int fontSize, bool bold = false)
  {
   ObjectCreate(0, name, OBJ_BUTTON, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, width);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, height);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bgCol);
   ObjectSetInteger(0, name, OBJPROP_COLOR, textCol);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, fontSize);
   ObjectSetString(0, name, OBJPROP_FONT, bold ? "Segoe UI Bold" : "Segoe UI");
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void CreateHLine(string name, double price, color col, ENUM_LINE_STYLE style, int width, string desc)
  {
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_HLINE, 0, 0, price);
   else
      ObjectSetDouble(0, name, OBJPROP_PRICE, price);

   ObjectSetInteger(0, name, OBJPROP_COLOR, col);
   ObjectSetInteger(0, name, OBJPROP_STYLE, style);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, width);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, true);
   ObjectSetInteger(0, name, OBJPROP_SELECTED, false);
   ObjectSetString(0, name, OBJPROP_TOOLTIP, desc);
  }

void DeleteAllObjects()
  {
   ObjectsDeleteAll(0, PREFIX);
  }
//+------------------------------------------------------------------+
