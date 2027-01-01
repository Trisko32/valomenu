#ifndef VM_ESP_VIEW_H
#define VM_ESP_VIEW_H

#import <UIKit/UIKit.h>
#import "ue4_reader.h"

@interface VMESPView : UIView
@property(nonatomic, assign) BOOL showBox;
@property(nonatomic, assign) BOOL showSkeleton;
@property(nonatomic, assign) BOOL showNames;
@property(nonatomic, assign) BOOL showDistance;
@property(nonatomic, assign) BOOL showHealth;
@property(nonatomic, assign) BOOL showRadar;

- (void)refreshWithEntities:(const VMEntity *)entities
                      count:(int)count
                     camera:(VMCamera)camera;
@end

#endif
