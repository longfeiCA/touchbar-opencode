#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 把自定义 item 挂到系统 Control Strip（私有 API addSystemTrayItem:）。
/// 成功返回 YES；若系统不再支持，返回 NO 而不是抛异常。
BOOL OCTBAddSystemTrayItem(id item);

/// 从系统托盘移除 item（私有 API removeSystemTrayItem:）。
BOOL OCTBRemoveSystemTrayItem(id item);

/// 让 Control Strip item 常驻（私有 API DFRElementSetControlStripPresenceForIdentifier）。
BOOL OCTBSetControlStripPresence(NSString *identifier, BOOL present);

/// 系统是否提供该方法，用于提前判断，避免无谓调用。
BOOL OCTBHasSystemTrayAPI(void);

/// 呈现整条 system modal Touch Bar（MTMR 同款私有 API）。
/// placement: 0 = 保留右侧 Control Strip；1 = 占满整条（隐藏 Control Strip）。
BOOL OCTBPresentSystemModalTouchBar(id touchBar, NSInteger placement, NSString *trayItemIdentifier);

/// 收起 system modal Touch Bar。
BOOL OCTBMinimizeSystemModalTouchBar(id touchBar);

/// 前台时是否在 Touch Bar 左上角画关闭按钮，MTMR 会关掉它。
BOOL OCTBSetSystemModalCloseBox(BOOL shows);

NS_ASSUME_NONNULL_END
