#ifndef VM_MOD_MENU_H
#define VM_MOD_MENU_H

#import <UIKit/UIKit.h>
#import "esp_view.h"

@interface VMModMenuVC : UIViewController
@property(nonatomic, weak) VMESPView *espView;
@end

void VMPresentMenu(void);
void VMDismissMenu(void);

#endif
