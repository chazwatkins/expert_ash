defmodule ExpertSpark.TreeExtension do
  defmodule Node do
    defstruct [:name, :config, :internal, :__spark_metadata__, children: []]
  end

  @node %Spark.Dsl.Entity{
    name: :branch,
    target: Node,
    args: [:name],
    recursive_as: :children,
    entities: [children: []],
    hide: [:internal],
    schema: [
      name: [type: :atom],
      internal: [type: :boolean],
      config: [
        type: :keyword_list,
        keys: [
          retry: [type: {:in, 1..3}, doc: "Attempts"],
          output: [
            type:
              {:or,
               [
                 {:literal, :off},
                 {:keyword_list, format: [type: {:in, [:csv, :json]}]},
                 {:keyword_list, format: [type: {:literal, :text}]}
               ]}
          ],
          port: [type: {:in, 1..65535}]
        ]
      ]
    ]
  }

  use Spark.Dsl.Extension,
    sections: [
      %Spark.Dsl.Section{
        name: :tree,
        sections: [
          %Spark.Dsl.Section{name: :nodes, entities: [@node], patchable?: true}
        ]
      }
    ]
end

defmodule ExpertSpark.Leaves do
  use Spark.Dsl.Extension,
    dsl_patches: [
      %Spark.Dsl.Patch.AddEntity{
        section_path: [:tree, :nodes],
        entity: %Spark.Dsl.Entity{
          name: :leaf,
          target: ExpertSpark.TreeExtension.Node,
          recursive_as: :children,
          args: [:name],
          schema: [name: [type: :atom]]
        }
      }
    ]
end

defmodule ExpertSpark.Grafts do
  use Spark.Dsl.Extension,
    dsl_patches: [
      %Spark.Dsl.Patch.AddEntity{
        section_path: [:tree, :nodes],
        entity: %Spark.Dsl.Entity{
          name: :graft,
          target: ExpertSpark.TreeExtension.Node,
          recursive_as: :children,
          entities: [children: []],
          args: [:name],
          schema: [name: [type: :atom]]
        }
      }
    ]
end

defmodule ExpertSpark.Tree do
  use Spark.Dsl, default_extensions: [extensions: [ExpertSpark.TreeExtension]]
end

defmodule ExpertSpark.PlainTree do
  use ExpertSpark.Tree
end

defmodule ExpertSpark.Orchard do
  use ExpertSpark.Tree, extensions: [ExpertSpark.Leaves, ExpertSpark.Grafts]

  tree do
    nodes do
      branch :outer do
        branch(:inner, config: [retry: 2, output: [format: :csv]])

        graft :new do
          leaf(:tip)
        end
      end
    end
  end
end
