#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

BOOL SOLIsPosterBoardProcess(void);
NSString *SOLPosterBoardTemporaryDirectory(void);
void SOLPosterBoardHandleDisplayView(UIView *view);
void SOLPosterLog(NSString *format, ...);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
