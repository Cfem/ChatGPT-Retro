#import <UIKit/UIKit.h>

@protocol ChatGPTLoginModalDelegate <NSObject>
- (void)chatGPTLoginDidComplete;
@end

@interface ChatGPTLoginModalViewController : UIViewController

@property (nonatomic, copy) NSString *clientID;
@property (nonatomic) BOOL requestConsent;
@property (nonatomic, weak) id<ChatGPTLoginModalDelegate> delegate;

@end
