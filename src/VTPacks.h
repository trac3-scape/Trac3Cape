#pragma once
#import <Foundation/Foundation.h>
NSString *VTSHA256(NSData *data);
NSString *VTPacksDirectory(void);
NSArray<NSDictionary *> *VTInstalledPacks(NSString *module);
NSDictionary *VTImportPack(NSData *data, NSString **error);
NSDictionary *VTPreparePack(NSDictionary *pack, NSString **error);
BOOL VTApplyPack(NSDictionary *pack, NSString **receiptPath, NSString **error);
NSArray<NSDictionary *> *VTReceipts(void);
BOOL VTRestoreReceipt(NSString *path, NSString **error);
NSDictionary *VTMakeFilePack(NSString *name, NSString *container, NSString *relativePath, NSData *original, NSData *replacement);
