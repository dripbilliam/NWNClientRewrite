import test from 'node:test';
import assert from 'node:assert/strict';
import {materialShaderParamBytes} from '../../../src/object_visual_data.js';

test('replicated shader parameters preserve native byte offsets, field order, signed values and resets',()=>{
 const scalar=Object.freeze({type:1,value:-2147483647,name:'pmh0_chest001',selector:'specularity'});
 const vector=Object.freeze({type:2,value:Object.freeze([1.25,-2,0.5,-0]),name:'abcdefghijklmnop-extra',selector:'x'.repeat(65)});
 const bytes=materialShaderParamBytes(Object.freeze([scalar,vector]));
 const expected=Buffer.alloc(216);
 expected.writeInt32LE(1,0);
 expected.write('pmh0_chest001',4);
 expected.write('specularity',21);
 expected.writeInt32LE(-2147483647,88);
 expected.writeInt32LE(2,108);
 expected.write('abcdefghijklmnop',112);
 expected.write('x'.repeat(64),129);
 expected.writeFloatLE(1.25,200);
 expected.writeFloatLE(-2,204);
 expected.writeFloatLE(0.5,208);
 expected.writeFloatLE(-0,212);
 assert.deepEqual(bytes,[...expected]);
 for(const value of [1,2]){
  expected.writeInt32LE(value,88);
  assert.deepEqual(materialShaderParamBytes([{...scalar,value}]),[...expected.subarray(0,108)]);
 }
 assert.deepEqual(materialShaderParamBytes([]),[]);
});
