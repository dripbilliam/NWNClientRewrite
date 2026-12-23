const B=bind=>({bind});
export function authoredNuiLayout(){return{title:'Authored native NUI',geometry:{x:40,y:50,w:1100,h:800},root:{type:'col',children:[
 {type:'row',height:50,children:[{type:'button',id:'next',label:'Open child',width:140},{type:'button_image',id:'image_button',label:'auth_image',width:50},{type:'button_select',id:'selected',label:'Select',value:B('selected'),width:100},{type:'check',id:'check',label:'Check',value:B('check')},{type:'spacer'}]},
 {type:'label',id:'label',value:{bind:'hex',number_flags:1,text_flags:2},height:25},
 {type:'text',id:'text',value:{strref:42},height:35,scrollbars:4},
 {type:'row',height:40,children:[{type:'textedit',id:'edit',label:'Name',value:B('name'),max:64},{type:'combo',id:'combo',elements:[['First',10],['Second',20]],value:B('choice')},{type:'slider',id:'slider',min:0,max:10,step:1,value:B('integer')},{type:'sliderf',id:'sliderf',min:0,max:1,step:.01,value:B('fraction')},{type:'progress',id:'progress',value:.6},{type:'color_picker',id:'color',value:B('color')}]},
 {type:'row',height:45,children:[{type:'options',id:'options',elements:[['One',1],['Two',2]],value:B('option')},{type:'tabbar',id:'tabs',elements:[['Tab A',1],['Tab B',2]],value:B('tab')},{type:'image',id:'image',value:'auth_image',width:50,height:45,image_aspect:5}]},
 {type:'textedit',id:'multiline',multiline:true,wordwrap:true,value:B('multi'),max:256,height:55},
 {type:'group',id:'replace',border:true,scrollbars:4,height:35,children:[{type:'label',id:'original',value:'Original group'}]},
 {type:'chart',id:'chart',height:90,value:[{type:0,color:{r:100,g:200,b:255,a:255},data:[1,3,2]},{type:1,color:{r:100,g:255,b:100,a:180},data:[2,1,3]}]},
 {type:'group',id:'drawing',height:100,draw_list:Array.from({length:8},(_,type)=>({type,color:{r:200,g:180,b:50,a:255},rect:{x:5+type*100,y:5,w:70,h:50},a:{x:10+type*100,y:10},b:{x:70+type*100,y:50},c:{x:30+type*100,y:30},ctrl0:{x:20+type*100,y:50},ctrl1:{x:50+type*100,y:10},radius:20,amin:0,amax:2,points:[0,0,40,0,20,40],fill:type%2===0,text:'Literal <b>',image:'auth_image'})),children:[]},
 {type:'list',id:'rows',row_count:B('count'),row_height:30,height:140,row_template:[[{type:'button',id:'row',label:B('names')},1,true],[{type:'check',id:'row_check',label:'Choose',value:B('checks')},100,false]]}
]}};}
